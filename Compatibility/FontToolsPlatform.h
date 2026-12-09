#pragma once
// Apple SDK spellings used by GSFontTools; scoped to this application build.
#include <stdint.h>
#ifdef __OBJC__
#import <Cocoa/Cocoa.h>
#define NSRectEdgeMinX NSMinXEdge
#define NSRectEdgeMinY NSMinYEdge
#define NSRectEdgeMaxX NSMaxXEdge
#define NSRectEdgeMaxY NSMaxYEdge
#include <endian.h>
#define CFSwapInt16BigToHost be16toh
#define CFSwapInt16HostToBig htobe16
#define CFSwapInt32BigToHost be32toh
#define CFSwapInt32HostToBig htobe32
typedef uint8_t UInt8;
#ifndef GS_FIXED_DEFINED
typedef int32_t Fixed;
#define GS_FIXED_DEFINED 1
#endif
#import <dispatch/dispatch.h>
#endif

#ifndef NS_TYPED_EXTENSIBLE_ENUM
#define NS_TYPED_EXTENSIBLE_ENUM
#endif
#ifndef __unused
#define __unused __attribute__((unused))
#endif
typedef uint8_t uint8;
#ifdef __cplusplus
#include <algorithm>
#endif
typedef uint16_t uint16;
typedef uint32_t uint32;
#define CFSwapInt64BigToHost be64toh
#define CFSwapInt64HostToBig htobe64
#ifdef __OBJC__
@interface NSString (GTK4FontToolsEncoding)
- (BOOL)getBytes:(void *)buffer maxLength:(NSUInteger)maxLength usedLength:(NSUInteger *)usedLength encoding:(NSStringEncoding)encoding options:(NSUInteger)options range:(NSRange)range remainingRange:(NSRange *)remainingRange;
@end
@interface NSObject (GTK4FontViewerDeclarations)
- (BOOL)tableView:(NSTableView *)view shouldShowCellExpansionForTableColumn:(NSTableColumn *)column row:(NSInteger)row;
@end
#endif

typedef uint32_t UInt32;
#define kTextEncodingMacRoman 0
#ifdef __OBJC__
#if defined(__COREFOUNDATION_CFBASE_H__) || defined(__COREFOUNDATION_CFDATA_H__)
// gnustep-corebase's CoreFoundation is there (through Foundation.h, or
// AppKit with Opal's CoreGraphics): keep its types and send the two
// conversions to Foundation under other names.
// Like the CF functions they return objects the caller owns, for
// CoreFoundation's CFBridgingRelease.
#if __has_feature(objc_arc)
#define GTK4_CF_RETAINED(type, object) ((__bridge_retained type)(object))
#else
#define GTK4_CF_RETAINED(type, object) ((type)[(object) retain])
#endif
static inline CFDataRef GTK4CFStringCreateExternalRepresentation(CFAllocatorRef allocator, CFStringRef string, CFStringEncoding encoding, UInt8 lossByte) {
    if (encoding != 0) return NULL;
    return GTK4_CF_RETAINED(CFDataRef, [(__bridge NSString *)string dataUsingEncoding:NSMacOSRomanStringEncoding allowLossyConversion:YES]);
}
static inline CFStringRef GTK4CFStringCreateFromExternalRepresentation(CFAllocatorRef allocator, CFDataRef data, CFStringEncoding encoding) {
    if (encoding != 0) return NULL;
    NSString *string = [[NSString alloc] initWithData:(__bridge NSData *)data encoding:NSMacOSRomanStringEncoding];
#if __has_feature(objc_arc)
    return (__bridge_retained CFStringRef)string;
#else
    return (CFStringRef)string;
#endif
}
#define CFStringCreateExternalRepresentation GTK4CFStringCreateExternalRepresentation
#define CFStringCreateFromExternalRepresentation GTK4CFStringCreateFromExternalRepresentation
#else
#define CFStringRef NSString *
typedef NSData *CFDataRef;
typedef uint32_t CFStringEncoding;
#define CFBridgingRelease(value) (value)
static inline NSData *CFStringCreateExternalRepresentation(void *allocator, NSString *string, CFStringEncoding encoding, uint8_t lossByte) {
    if (encoding != 0) return nil;
    return [string dataUsingEncoding:NSMacOSRomanStringEncoding allowLossyConversion:YES];
}
static inline NSString *CFStringCreateFromExternalRepresentation(void *allocator, NSData *data, CFStringEncoding encoding) {
    if (encoding != 0) return nil;
    return [[NSString alloc] initWithData:data encoding:NSMacOSRomanStringEncoding];
}
#endif
#endif
