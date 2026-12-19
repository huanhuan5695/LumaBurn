#pragma once
#include <stdint.h>
typedef struct { double z[2][4]; } LBFilter;
double lb_energy(LBFilter *filter, const int16_t *pcm, int frames, double *peak);
int lb_read_audio(int fd, uint32_t sector, uint32_t count, void *bytes);
