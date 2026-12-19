#include "CDSupport.h"
#include <math.h>
#include <errno.h>
#include <IOKit/storage/IOCDMediaBSDClient.h>

// BS.1770 K weighting, shelf then RLB high-pass, for 44100 Hz stereo only.
// Preserve filter state across all 100 ms hops, including silent sections.
double lb_energy(LBFilter *filter, const int16_t *pcm, int frames, double *peak) {
    double sum = 0;
    for (int i = 0; i < frames; i++) {
        for (int ch = 0; ch < 2; ch++) {
            double *z = filter->z[ch];
            double x = *pcm++ / 32768.0;
            *peak = fmax(*peak, fabs(x));
            double y = 1.5308412300503478*x + z[0];
            z[0] = -2.6509799951547297*x + 1.6636551132560204*y + z[1];
            z[1] = 1.169079079921587*x - 0.7125954280732254*y;
            double out = y + z[2];
            z[2] = -2*y + 1.989169673629796*out + z[3];
            z[3] = y - 0.9891990357870393*out;
            sum += out*out;
        }
    }
    return sum;
}

// A read-only file descriptor and CD-DA user area only, no drive configuration.
int lb_read_audio(int fd, uint32_t sector, uint32_t count, void *bytes) {
    if (!count || count > 32 || !bytes) return EINVAL;
    dk_cd_read_t req = {0};
    req.offset = (uint64_t)sector * 2352;
    req.sectorType = kCDSectorTypeCDDA;
    req.sectorArea = kCDSectorAreaUser;
    req.bufferLength = count * 2352;
    req.buffer = bytes;
    if (ioctl(fd, DKIOCCDREAD, &req) < 0) return errno;
    return req.bufferLength == count * 2352 ? 0 : EIO;
}
