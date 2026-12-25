#ifndef DRIVE_SMART_H
#define DRIVE_SMART_H

typedef struct { char model[41]; char serial[21]; double celsius; int percentUsed; } DriveReading;

/// Asks NVMe drives, built in or connected by Thunderbolt, for their own temperature. Returns how many answered.
/// USB drives are missing: macOS offers no way to ask them.
int DriveSMARTRead(DriveReading *readings, int capacity);

#endif
