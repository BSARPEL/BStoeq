#include "DriveSMART.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <stdlib.h>
#include <string.h>

static int readDrive(io_service_t service, DriveReading *reading) {
    IOCFPlugInInterface **plugIn = NULL; SInt32 score = 0; int found = 0;
    if (IOCreatePlugInInterfaceForService(service, kIONVMeSMARTUserClientTypeID, kIOCFPlugInInterfaceID, &plugIn, &score) != kIOReturnSuccess || !plugIn) return 0;
    IONVMeSMARTInterface **smart = NULL;
    if ((*plugIn)->QueryInterface(plugIn, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID), (LPVOID *)&smart) == S_OK && smart) {
        NVMeSMARTData data; memset(&data, 0, sizeof data);
        if ((*smart)->SMARTReadData(smart, &data) == kIOReturnSuccess && data.TEMPERATURE > 0) {
            memset(reading, 0, sizeof *reading);
            // Kelvin
            reading->celsius = data.TEMPERATURE - 273.15; reading->percentUsed = data.PERCENTAGE_USED;
            NVMeIdentifyControllerStruct *identity = calloc(1, sizeof *identity);
            if (identity && (*smart)->GetIdentifyData(smart, identity, 0) == kIOReturnSuccess) {
                memcpy(reading->model, identity->MODEL_NUMBER, 40); memcpy(reading->serial, identity->SERIAL_NUMBER, 20);
            }
            free(identity);
            for (int i = 39; i >= 0 && (reading->model[i] == ' ' || !reading->model[i]); i--) reading->model[i] = 0;
            found = 1;
        }
        (*smart)->Release(smart);
    }
    IODestroyPlugInInterface(plugIn);
    return found;
}

int DriveSMARTRead(DriveReading *readings, int capacity) {
    CFMutableDictionaryRef match = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFMutableDictionaryRef property = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(property, CFSTR(kIOPropertyNVMeSMARTCapableKey), kCFBooleanTrue);
    CFDictionarySetValue(match, CFSTR(kIOPropertyMatchKey), property);
    CFRelease(property);
    io_iterator_t iterator = 0; int count = 0;
    // The call takes over the dictionary.
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) != KERN_SUCCESS) return 0;
    io_service_t service;
    while ((service = IOIteratorNext(iterator))) {
        if (count < capacity) count += readDrive(service, &readings[count]);
        IOObjectRelease(service);
    }
    IOObjectRelease(iterator);
    return count;
}
