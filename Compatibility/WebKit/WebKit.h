#pragma once
#import <AppKit/AppKit.h>
// The GTK4Native SDK supplies the loading API used by embedded web views.
@interface WKWebView : NSView
- (void)loadHTMLString:(NSString *)string baseURL:(NSURL *)baseURL;
- (void)loadRequest:(NSURLRequest *)request;
@end
