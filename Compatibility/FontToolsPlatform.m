#import "FontToolsPlatform.h"

#import "WebKit/WebKit.h"
#import "../GTK4NativeView.h"

#ifdef GTK4_NATIVE_WEBKIT
#include <webkit/webkit.h>
#endif

NSString * const WKErrorDomain = @"WKErrorDomain";

@implementation WKNavigation
@end

@interface WKWebView ()
- (void)applyPreferences;
@end

@implementation WKPreferences {
    NSHashTable *_webViews;
}

- (instancetype)init {
    if ((self = [super init])) {
        _javaScriptEnabled = YES;
        _webViews = [NSHashTable weakObjectsHashTable];
    }
    return self;
}

- (void)addWebView:(WKWebView *)webView {
    [_webViews addObject:webView];
}

- (void)setJavaScriptEnabled:(BOOL)flag {
    _javaScriptEnabled = flag;
    for (WKWebView *webView in [_webViews allObjects]) [webView applyPreferences];
}
@end

@implementation WKWebViewConfiguration
- (instancetype)init {
    if ((self = [super init])) _preferences = [WKPreferences new];
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    WKWebViewConfiguration *copy = [[[self class] allocWithZone:zone] init];
    copy.preferences = _preferences;
    return copy;
}
@end

@interface WKWebView () <GTK4NativeCustomView>
#ifdef GTK4_NATIVE_WEBKIT
- (void)loadChanged:(WebKitLoadEvent)event;
- (void)loadFailed:(WebKitLoadEvent)event error:(GError *)error;
#else
- (void)openSpecification:(id)sender;
#endif
@end

#ifdef GTK4_NATIVE_WEBKIT
static void loadChanged(WebKitWebView *view, WebKitLoadEvent event, gpointer data) {
    [(__bridge WKWebView *)data loadChanged:event];
}

static gboolean loadFailed(WebKitWebView *view, WebKitLoadEvent event, gchar *uri, GError *error, gpointer data) {
    [(__bridge WKWebView *)data loadFailed:event error:error];
    return FALSE;
}

static NSError *errorFromGError(GError *error, NSInteger code) {
    NSString *message = error && error->message ? @(error->message) : @"The operation failed.";
    return [NSError errorWithDomain:WKErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}

static id objectFromJSCValue(JSCValue *value, NSError **error) {
    if (!value || jsc_value_is_undefined(value) || jsc_value_is_null(value)) return nil;
    if (jsc_value_is_boolean(value)) return @((BOOL)jsc_value_to_boolean(value));
    if (jsc_value_is_number(value)) return @(jsc_value_to_double(value));
    if (jsc_value_is_string(value)) {
        char *string = jsc_value_to_string(value);
        NSString *result = string ? @(string) : nil;
        g_free(string);
        return result;
    }
    char *json = jsc_value_to_json(value, 0);
    id result = nil;
    if (json) {
        NSData *data = [NSData dataWithBytes:json length:strlen(json)];
        result = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:NULL];
        g_free(json);
    }
    if (!result && error) {
        *error = [NSError errorWithDomain:WKErrorDomain code:WKErrorJavaScriptResultTypeIsUnsupported
            userInfo:@{NSLocalizedDescriptionKey: @"JavaScript execution returned a result of an unsupported type"}];
    }
    return result;
}

static void javaScriptFinished(GObject *object, GAsyncResult *asyncResult, gpointer data) {
    void (^handler)(id, NSError *) = (__bridge_transfer void (^)(id, NSError *))data;
    GError *gError = NULL;
    JSCValue *value = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(object), asyncResult, &gError);
    id result = nil;
    NSError *error = nil;
    if (gError) {
        BOOL exception = gError->domain == WEBKIT_JAVASCRIPT_ERROR;
        error = errorFromGError(gError, exception ? WKErrorJavaScriptExceptionOccurred : WKErrorUnknown);
        g_error_free(gError);
    } else {
        result = objectFromJSCValue(value, &error);
    }
    if (value) g_object_unref(value);
    if (handler) handler(result, error);
}
#else
static void openBrowser(GtkButton *button, gpointer data) {
    [(__bridge WKWebView *)data openSpecification:nil];
}
static void releaseBrowser(gpointer data) { id owner = (__bridge_transfer id)data; (void)owner; }
#endif

/* A JavaScript completion handler to call from the run loop. */
@interface GTK4WKCompletion : NSObject {
@public
    void (^handler)(id, NSError *);
    NSError *error;
}
- (void)fire;
@end

@implementation GTK4WKCompletion
- (void)fire { handler(nil, error); }
@end

@implementation WKWebView {
    WKWebViewConfiguration *_configuration;
    NSURLRequest *_request;
    NSString *_html;
    NSURL *_baseURL;
    WKNavigation *_pendingNavigation;	// Asked for, not yet started.
    WKNavigation *_navigation;		// Started, not yet finished.
#ifdef GTK4_NATIVE_WEBKIT
    WebKitWebView *_webView;
#else
    GtkWidget *_openButton;
#endif
}

- (instancetype)initWithFrame:(NSRect)frame configuration:(WKWebViewConfiguration *)configuration {
    if ((self = [super initWithFrame:frame])) _configuration = [configuration copy];
    return self;
}

- (WKWebViewConfiguration *)configuration {
    if (!_configuration) _configuration = [WKWebViewConfiguration new];
    return _configuration;
}

- (void)applyPreferences {
    WKPreferences *preferences = self.configuration.preferences;
    [preferences addWebView:self];
#ifdef GTK4_NATIVE_WEBKIT
    if (_webView) {
        WebKitSettings *settings = webkit_web_view_get_settings(_webView);
        // Page scripts only: scripts the app evaluates run either way, as on macOS.
        webkit_settings_set_enable_javascript_markup(settings, preferences == nil || preferences.javaScriptEnabled);
    }
#endif
}

- (NSURL *)URL {
#ifdef GTK4_NATIVE_WEBKIT
    const char *uri = _webView ? webkit_web_view_get_uri(_webView) : NULL;
    if (uri && *uri) return [NSURL URLWithString:@(uri)];
#endif
    return _request.URL ?: _baseURL;
}

- (NSString *)title {
#ifdef GTK4_NATIVE_WEBKIT
    const char *title = _webView ? webkit_web_view_get_title(_webView) : NULL;
    if (title) return @(title);
#endif
    return nil;
}

- (BOOL)isLoading {
#ifdef GTK4_NATIVE_WEBKIT
    return _webView && webkit_web_view_is_loading(_webView);
#else
    return NO;
#endif
}

- (void)applyLoad {
#ifdef GTK4_NATIVE_WEBKIT
    if (!_webView) return;
    if (_html != nil) {
        webkit_web_view_load_html(_webView, _html.UTF8String, _baseURL.absoluteString.UTF8String);
    } else if (_request != nil) {
        WebKitURIRequest *request = webkit_uri_request_new(_request.URL.absoluteString.UTF8String);
        SoupMessageHeaders *headers = webkit_uri_request_get_http_headers(request);
        if (headers) {
            NSDictionary<NSString *, NSString *> *fields = _request.allHTTPHeaderFields;
            for (NSString *name in fields) {
                soup_message_headers_replace(headers, name.UTF8String, fields[name].UTF8String);
            }
        }
        webkit_web_view_load_request(_webView, request);
        g_object_unref(request);
    }
#else
    if (_openButton) gtk_widget_set_sensitive(_openButton, [_request.URL.scheme isEqualToString:@"https"]);
#endif
}

#ifdef GTK4_NATIVE_WEBKIT
- (void)loadChanged:(WebKitLoadEvent)event {
    id<WKNavigationDelegate> delegate = self.navigationDelegate;
    if (event == WEBKIT_LOAD_STARTED) {
        // A load the page started itself, such as a followed link, gets its own navigation.
        _navigation = _pendingNavigation ?: [WKNavigation new];
        _pendingNavigation = nil;
    }
    WKNavigation *navigation = _navigation;
    if (event == WEBKIT_LOAD_STARTED) {
        if ([delegate respondsToSelector:@selector(webView:didStartProvisionalNavigation:)])
            [delegate webView:self didStartProvisionalNavigation:navigation];
    } else if (event == WEBKIT_LOAD_COMMITTED) {
        if ([delegate respondsToSelector:@selector(webView:didCommitNavigation:)])
            [delegate webView:self didCommitNavigation:navigation];
    } else if (event == WEBKIT_LOAD_FINISHED) {
        // After load-failed, WebKitGTK still reports the load as finished.
        _navigation = nil;
        if (navigation && [delegate respondsToSelector:@selector(webView:didFinishNavigation:)])
            [delegate webView:self didFinishNavigation:navigation];
    }
}

- (void)loadFailed:(WebKitLoadEvent)event error:(GError *)gError {
    id<WKNavigationDelegate> delegate = self.navigationDelegate;
    WKNavigation *navigation = _navigation;
    NSError *error = errorFromGError(gError, WKErrorUnknown);
    _navigation = nil;
    if (event == WEBKIT_LOAD_COMMITTED) {
        if ([delegate respondsToSelector:@selector(webView:didFailNavigation:withError:)])
            [delegate webView:self didFailNavigation:navigation withError:error];
    } else if ([delegate respondsToSelector:@selector(webView:didFailProvisionalNavigation:withError:)]) {
        [delegate webView:self didFailProvisionalNavigation:navigation withError:error];
    }
}

- (void)forgetWebView {
    if (!_webView) return;
    g_signal_handlers_disconnect_by_data(_webView, (__bridge void *)self);
    g_object_remove_weak_pointer(G_OBJECT(_webView), (gpointer *)&_webView);
    _webView = NULL;
}
#endif

- (GtkWidget *)gtk4NativeWidget {
#ifdef GTK4_NATIVE_WEBKIT
    [self forgetWebView];
    GtkWidget *widget = webkit_web_view_new();
    _webView = WEBKIT_WEB_VIEW(widget);
    g_object_add_weak_pointer(G_OBJECT(widget), (gpointer *)&_webView);
    g_signal_connect(widget, "load-changed", G_CALLBACK(loadChanged), (__bridge void *)self);
    g_signal_connect(widget, "load-failed", G_CALLBACK(loadFailed), (__bridge void *)self);
    [self applyPreferences];
    [self applyLoad];
    return widget;
#else
    if (_openButton) g_object_remove_weak_pointer(G_OBJECT(_openButton),(gpointer *)&_openButton);
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL,0);
    GtkWidget *label = gtk_label_new("Embedded web content requires WebKitGTK.");
    gtk_widget_set_halign(label, GTK_ALIGN_START);
    gtk_widget_set_margin_start(label, 12);
    gtk_widget_set_margin_top(label, 12);
    gtk_box_append(GTK_BOX(box), label);
    _openButton = gtk_button_new_with_label("Open in browser");
    g_object_add_weak_pointer(G_OBJECT(_openButton),(gpointer *)&_openButton);
    gtk_widget_set_halign(_openButton,GTK_ALIGN_START);
    gtk_widget_set_valign(_openButton,GTK_ALIGN_START);
    gtk_widget_set_margin_start(_openButton,12);
    gtk_widget_set_margin_top(_openButton,12);
    gtk_widget_set_margin_end(_openButton,12);
    gtk_widget_set_margin_bottom(_openButton,12);
    [self applyLoad];
    g_object_set_data_full(G_OBJECT(box),"appkit-specification-owner",(__bridge_retained void *)self,releaseBrowser);
    g_signal_connect(_openButton,"clicked",G_CALLBACK(openBrowser),(__bridge void *)self);
    gtk_box_append(GTK_BOX(box),_openButton);
    return box;
#endif
}

- (WKNavigation *)loadHTMLString:(NSString *)string baseURL:(NSURL *)baseURL {
    _request = nil;
    _html = [string copy];
    _baseURL = [baseURL copy];
    WKNavigation *navigation = [WKNavigation new];
    _pendingNavigation = navigation;
    [self applyLoad];
    return navigation;
}

- (WKNavigation *)loadRequest:(NSURLRequest *)request {
    if (request.URL.absoluteString.length == 0) return nil;
    NSString *method = request.HTTPMethod ?: @"GET";
    if (![method isEqualToString:@"GET"] || request.HTTPBody.length || request.HTTPBodyStream) {
        NSLog(@"WKWebView: only GET requests without a body are supported.");
        return nil;
    }
    _request = [request copy];
    _html = nil;
    _baseURL = nil;
    WKNavigation *navigation = [WKNavigation new];
    _pendingNavigation = navigation;
    [self applyLoad];
    return navigation;
}

- (void)evaluateJavaScript:(NSString *)javaScriptString
         completionHandler:(void (^)(id result, NSError *error))completionHandler {
#ifdef GTK4_NATIVE_WEBKIT
    if (_webView) {
        const char *script = javaScriptString.UTF8String ?: "";
        webkit_web_view_evaluate_javascript(_webView, script, -1, NULL, NULL, NULL, javaScriptFinished,
            (__bridge_retained void *)[completionHandler copy]);
        return;
    }
#endif
    if (!completionHandler) return;
    NSError *error = [NSError errorWithDomain:WKErrorDomain code:WKErrorUnknown
        userInfo:@{NSLocalizedDescriptionKey: @"This web view cannot run JavaScript without WebKitGTK."}];
    // Called later from the run loop, as WebKit does.
    GTK4WKCompletion *completion = [GTK4WKCompletion new];
    completion->handler = [completionHandler copy];
    completion->error = error;
    [completion performSelector:@selector(fire) withObject:nil afterDelay:0];
}

#ifndef GTK4_NATIVE_WEBKIT
- (void)openSpecification:(id)sender {
    NSURL *url = _request.URL;
    if ([url.scheme isEqualToString:@"https"]) [[NSWorkspace sharedWorkspace] openURL:url];
}
#endif

- (void)dealloc {
#ifdef GTK4_NATIVE_WEBKIT
    [self forgetWebView];
#else
    if (_openButton) g_object_remove_weak_pointer(G_OBJECT(_openButton),(gpointer *)&_openButton);
#endif
}
@end
