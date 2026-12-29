#ifndef FL_SENSOR_H
#define FL_SENSOR_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// A coarse map of the sensor, one cell per block of photosites, in sensor orientation.
typedef struct {
    int width;
    int height;
    /// 1 where the block contains saturated photosites.
    uint8_t *highlights;
    /// 1 where the block's mean signal is within the noise floor.
    uint8_t *shadows;
    /// LibRaw orientation of the image: 0 none, 3 = 180 degrees, 5 = 90 CCW, 6 = 90 CW.
    int flip;
    /// Raw level treated as saturated, and the black level, for reporting.
    int saturation;
    int black;
    /// Exact share of photosites at saturation, over the cropped image area.
    double saturatedFraction;
} FLSensorMap;

/// Reads undemosaiced sensor data and classifies it.
/// Returns 0 on success; any other value means the file has no Bayer data LibRaw can read,
/// in which case no claim about the sensor should be made.
int fl_sensor_map_create(const char *path, int block, FLSensorMap *out);
void fl_sensor_map_free(FLSensorMap *map);

#ifdef __cplusplus
}
#endif

#endif
