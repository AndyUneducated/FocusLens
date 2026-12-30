// C entry point that hides LibRaw's C++ API from Swift.

#include "include/FLSensor.h"
#include "LibRaw/libraw/libraw.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <new>


int fl_sensor_map_create(const char *path, int block, FLSensorMap *out) {
    if (!path || !out || block < 1) return -1;
    std::memset(out, 0, sizeof(*out));

    LibRaw *raw = new (std::nothrow) LibRaw();
    if (!raw) return -1;
    int rc = raw->open_file(path);
    if (rc == LIBRAW_SUCCESS) rc = raw->unpack();
    const ushort *image = rc == LIBRAW_SUCCESS ? raw->imgdata.rawdata.raw_image : nullptr;
    if (!image) {
        // Not a Bayer file LibRaw can unpack (for example a linear DNG such as Apple ProRAW).
        delete raw;
        return rc == LIBRAW_SUCCESS ? -2 : rc;
    }

    const libraw_image_sizes_t &sizes = raw->imgdata.sizes;
    const libraw_colordata_t &color = raw->imgdata.color;

    // Area the camera itself renders (its JPEG/HEIF crop), so the map lines up with the picture.
    int left = sizes.left_margin, top = sizes.top_margin, width = sizes.width, height = sizes.height;
    const libraw_raw_inset_crop_t &crop = sizes.raw_inset_crops[0];
    if (crop.cwidth > 0 && crop.cheight > 0 && crop.cleft != 0xffff && crop.ctop != 0xffff &&
        crop.cleft + crop.cwidth <= sizes.raw_width && crop.ctop + crop.cheight <= sizes.raw_height) {
        left = crop.cleft;
        top = crop.ctop;
        width = crop.cwidth;
        height = crop.cheight;
    }
    // Fuji SuperCCD files report a rotated geometry that does not describe the raw buffer, and
    // any file can carry margins that point outside it. Make no claim rather than read past it.
    if (raw->imgdata.rawdata.ioparams.fuji_width != 0 || left < 0 || top < 0 || width < block || height < block ||
        left + width > sizes.raw_width || top + height > sizes.raw_height) {
        delete raw;
        return -3;
    }

    // Saturation: the level the maker declares linear, else the format maximum.
    unsigned saturation = color.maximum;
    for (int c = 0; c < 4; c++) {
        if (color.linear_max[c] > 0 && (unsigned)color.linear_max[c] < saturation) saturation = (unsigned)color.linear_max[c];
    }
    if (saturation == 0) saturation = 65535;
    const unsigned threshold = (unsigned)(saturation * 0.99);
    unsigned black = color.black;
    unsigned channelBlack[4];
    for (int c = 0; c < 4; c++) channelBlack[c] = black + color.cblack[c];
    // DNG files give the black level as a repeating pattern after the four per-channel values
    // (its size in cblack[4] x cblack[5]); LibRaw only folds it in during processing, which
    // this function does not run. Without it the black of most Bayer DNGs would read as zero.
    const unsigned patternRows = color.cblack[4], patternCols = color.cblack[5];
    const bool hasPattern = patternRows > 0 && patternCols > 0 &&
        (unsigned long long)patternRows * patternCols <= (unsigned long long)(LIBRAW_CBLACK_SIZE - 6);
    double patternMean = 0;
    if (hasPattern) {
        for (unsigned i = 0; i < patternRows * patternCols; i++) patternMean += color.cblack[6 + i];
        patternMean /= (double)(patternRows * patternCols);
    }
    // A signal more than 12 stops below saturation is treated as lost in noise.
    const double range = std::max(1.0, (double)saturation - (double)channelBlack[1] - patternMean);
    const double noiseFloor = std::max(2.0, range / 4096.0);

    const int cols = width / block, rows = height / block;
    uint8_t *highlights = (uint8_t *)std::calloc((size_t)cols * rows, 1);
    uint8_t *shadows = (uint8_t *)std::calloc((size_t)cols * rows, 1);
    if (!highlights || !shadows) {
        std::free(highlights);
        std::free(shadows);
        delete raw;
        return -1;
    }

    unsigned long long saturatedSites = 0;
    const int rawWidth = sizes.raw_width;
    for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
            int saturated = 0;
            double signal = 0;
            for (int y = 0; y < block; y++) {
                const int row = top + r * block + y;
                const ushort *line = image + (size_t)row * rawWidth + left + c * block;
                for (int x = 0; x < block; x++) {
                    const unsigned v = line[x];
                    if (v >= threshold) saturated++;
                    // Colour and black pattern are indexed from the active area, not the buffer.
                    const int ar = row - sizes.top_margin, ac = left + c * block + x - sizes.left_margin;
                    unsigned b = channelBlack[raw->COLOR(ar < 0 ? 0 : ar, ac < 0 ? 0 : ac) & 3];
                    if (hasPattern && ar >= 0 && ac >= 0) {
                        b += color.cblack[6 + ((unsigned)ar % patternRows) * patternCols + ((unsigned)ac % patternCols)];
                    }
                    signal += v > b ? (double)(v - b) : 0.0;
                }
            }
            saturatedSites += (unsigned long long)saturated;
            const int sites = block * block;
            // A demosaiced pixel is unreliable as soon as one of the photosites it is built from
            // is saturated. Large blocks ask for two, so a single hot pixel does not flag them.
            if (saturated >= (sites >= 64 ? 2 : 1)) highlights[(size_t)r * cols + c] = 1;
            if (signal / sites < noiseFloor) shadows[(size_t)r * cols + c] = 1;
        }
    }

    out->width = cols;
    out->height = rows;
    out->highlights = highlights;
    out->shadows = shadows;
    out->flip = sizes.flip;
    out->saturation = (int)saturation;
    out->black = (int)(channelBlack[1] + patternMean + 0.5);
    out->saturatedFraction = (double)saturatedSites / ((double)cols * rows * block * block);
    delete raw;
    return 0;
}

void fl_sensor_map_free(FLSensorMap *map) {
    if (!map) return;
    std::free(map->highlights);
    std::free(map->shadows);
    map->highlights = nullptr;
    map->shadows = nullptr;
}
