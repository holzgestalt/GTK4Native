#pragma once
// Apple SDK spellings used by GSFontTools; scoped to this application build.
//
// What Apple's SDK has comes from GNUstep, as on macOS: Foundation.h
// includes gnustep-corebase's CoreFoundation (CFString, CFData, CFByteOrder,
// UInt8 and the like) and libdispatch, and libs-base and libs-gui have the
// rest. Only what isn't Apple API is left here.
#include <stdint.h>
#ifdef __OBJC__
#if !__has_include(<CoreFoundation/CoreFoundation.h>)
#error GSFontTools needs gnustep-corebase: build libs-corebase into this GNUstep
#endif
#import <Cocoa/Cocoa.h>
#endif

typedef uint8_t uint8;
typedef uint16_t uint16;
typedef uint32_t uint32;
#ifdef __cplusplus
#include <algorithm>
#endif
