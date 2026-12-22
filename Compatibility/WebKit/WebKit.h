#pragma once
#import <AppKit/AppKit.h>
// The GTK4Native SDK supplies the part of WebKit's API that embedded web
// views use.  With WebKitGTK the view shows the page; without it, it offers
// to open the page in the browser.

@class WKWebView;

extern NSString * const WKErrorDomain;

typedef NS_ENUM(NSInteger, WKErrorCode) {
    WKErrorUnknown = 1,
    WKErrorWebContentProcessTerminated = 2,
    WKErrorWebViewInvalidated = 3,
    WKErrorJavaScriptExceptionOccurred = 4,
    WKErrorJavaScriptResultTypeIsUnsupported = 5,
};

/** Identifies one page load; passed to the navigation delegate. */
@interface WKNavigation : NSObject
@end

@interface WKPreferences : NSObject
/** Whether the page's own scripts run.  As on macOS, scripts passed to
 * -evaluateJavaScript:completionHandler: run either way.  Default: YES. */
@property (nonatomic) BOOL javaScriptEnabled;
@end

@interface WKWebViewConfiguration : NSObject <NSCopying>
@property (nonatomic, strong) WKPreferences *preferences;
@end

@protocol WKNavigationDelegate <NSObject>
@optional
- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error;
- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error;
@end

@interface WKWebView : NSView
- (instancetype)initWithFrame:(NSRect)frame configuration:(WKWebViewConfiguration *)configuration;

/** The view's configuration.  Changing its preferences changes the view. */
@property (nonatomic, readonly, copy) WKWebViewConfiguration *configuration;
@property (nonatomic, weak) id<WKNavigationDelegate> navigationDelegate;
/** The address of the page shown, or of the request being loaded. */
@property (nonatomic, readonly, copy) NSURL *URL;
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;

- (WKNavigation *)loadHTMLString:(NSString *)string baseURL:(NSURL *)baseURL;
- (WKNavigation *)loadRequest:(NSURLRequest *)request;

/** Runs script in the page and calls completionHandler on the main thread
 * with its result: an NSString, NSNumber, NSArray, NSDictionary or nil.
 * Without WebKitGTK it fails with WKErrorUnknown. */
- (void)evaluateJavaScript:(NSString *)javaScriptString
         completionHandler:(void (^)(id result, NSError *error))completionHandler;
@end
