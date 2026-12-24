#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSDisplayServer.h>
#import "GTK4NativeWindow.h"
#import "GTK4NativeImages.h"
#import "GTK4NativeMenu.h"
#import "GTK4NativeTable.h"
#import "GTK4NativeControls.h"
#import "GTK4NativeClip.h"
#import "GTK4NativeCustomView.h"
#import <GNUstepGUI/GSToolbarView.h>

// Keep the AppKit view attached for toolbar ownership and validation.
@interface GSWindowDecorationView (GTK4NativeToolbarPrivate)
- (void)addToolbarView:(GSToolbarView *)view;
- (void)removeToolbarView:(GSToolbarView *)view;
- (void)adjustToolbarView:(GSToolbarView *)view;
@end
@interface NSToolbar (GTK4NativePrivate)
- (GSToolbarView *)_toolbarView;
@end
@interface GSToolbarView (GTK4NativePrivate)
- (CGFloat)_heightFromLayout;
@end
#include <gdk/x11/gdkx.h>
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/Xutil.h>
#include <math.h>

// The desktop sees the GTK host, while AppKit assigns application metadata to
// its embedded X11 child. Preserve that metadata on the visible top-level.
static void copyApplicationProperty(Display *display, Window child, Window host, const char *name)
{
  Atom property = XInternAtom(display, name, False), type;
  int format;
  unsigned long count, remaining;
  unsigned char *data = NULL;
  if (XGetWindowProperty(display, child, property, 0, 0, False, AnyPropertyType,
        &type, &format, &count, &remaining, &data) != Success) return;
  if (data) XFree(data);
  data = NULL;
  if (type == None || remaining == 0) return;
  if (XGetWindowProperty(display, child, property, 0, (remaining + 3) / 4,
        False, AnyPropertyType, &type, &format, &count, &remaining, &data) == Success
      && data && type != None && remaining == 0) {
    XChangeProperty(display, host, property, type, format, PropModeReplace, data, count);
  }
  if (data) XFree(data);
}

static void setApplicationIcon(Display *display, Window host)
{
  // The AppKit backend only sets _NET_WM_ICON when it detects an EWMH
  // window manager. Set it directly on our host, including on bare X servers.
  NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:[[NSApp applicationIconImage] TIFFRepresentation]];
  NSInteger width = [bitmap pixelsWide], height = [bitmap pixelsHigh];
  if (width <= 0 || height <= 0) return;
  NSMutableData *data = [NSMutableData dataWithLength:(2 + width * height) * sizeof(unsigned long)];
  unsigned long *pixels = [data mutableBytes];
  pixels[0] = width; pixels[1] = height;
  for (NSInteger y = 0; y < height; y++) for (NSInteger x = 0; x < width; x++) {
    NSColor *color = [[bitmap colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
    unsigned long red = lround([color redComponent] * 255);
    unsigned long green = lround([color greenComponent] * 255);
    unsigned long blue = lround([color blueComponent] * 255);
    unsigned long alpha = lround([color alphaComponent] * 255);
    pixels[2 + y * width + x] = (alpha << 24) | (red << 16) | (green << 8) | blue;
  }
  XChangeProperty(display, host, XInternAtom(display, "_NET_WM_ICON", False),
    XA_CARDINAL, 32, PropModeReplace, (unsigned char *)pixels, 2 + width * height);
}

BOOL GTK4NativeWindowsAvailable(void)
{
  if (g_strcmp0(g_getenv("GTK_CSD"), "0") == 0) return NO;
  if (g_getenv("GTK4_NATIVE_WINDOWS") && !strcmp(g_getenv("GTK4_NATIVE_WINDOWS"), "0")) return NO;
  if (![GSCurrentServer() isKindOfClass:NSClassFromString(@"XGServer")]
      || !GDK_IS_X11_DISPLAY(gdk_display_get_default())) return NO;
  return YES;
}
static int nativeDisplayScale(void)
{
  GListModel *monitors = gdk_display_get_monitors(gdk_display_get_default());
  GdkMonitor *monitor = g_list_model_get_item(monitors, 0);
  int scale = monitor ? gdk_monitor_get_scale_factor(monitor) : 1;
  if (monitor) g_object_unref(monitor);
  return MAX(1, scale);
}
GtkWindow *GTK4NativeHostForWindow(NSWindow *window)
{
  NSView *view = [window contentView];
  while ([view superview]) view = [view superview];
  if ([view isKindOfClass:[GTK4NativeWindowDecorationView class]])
    return GTK_WINDOW(((GTK4NativeWindowDecorationView *)view)->_host);
  return NULL;
}
GtkWidget *GTK4NativeWidgetForView(NSView *source)
{
  NSView *view=source.window.contentView;
  while(view.superview) view=view.superview;
  if([view isKindOfClass:[GTK4NativeWindowDecorationView class]])
    {
      GtkWidget *widget=[((GTK4NativeWindowDecorationView *)view)->_nativeControls widgetForView:source];
      GtkWidget *scroller=widget?g_object_get_data(G_OBJECT(widget),"appkit-scroll-widget"):NULL;
      return scroller?:widget;
    }
  return NULL;
}
static CGFloat nativeTitleHeight(void)
{
  static CGFloat height;
  if (!height) {
    GtkWidget *host = gtk_window_new();
    g_object_ref_sink(host);
    GtkWidget *bar = gtk_header_bar_new();
    gtk_widget_add_css_class(bar, "default-decoration");
    gtk_window_set_titlebar(GTK_WINDOW(host), bar);
    gtk_widget_realize(host);
    int minimum, natural;
    gtk_widget_measure(bar, GTK_ORIENTATION_VERTICAL, -1, &minimum, &natural, NULL, NULL);
    height = MAX(1, natural);
    gtk_window_destroy(GTK_WINDOW(host));
    g_object_unref(host);
  }
  return height;
}
static BOOL hostedStyle(NSUInteger style)
{
  return (style & NSTitledWindowMask) && !(style & (NSIconWindowMask | NSMiniWindowMask));
}
static gboolean hostClose(GtkWindow *host, gpointer data)
{
  GTK4NativeWindowDecorationView *view = [(id)data retain];
  NSWindow *owner = [view window];
  if (![NSApp modalWindow] || [NSApp modalWindow] == owner || [owner worksWhenModal])
    [owner performClose:nil];
  [view release];
  return TRUE; // AppKit decides whether an edited document may close.
}
static BOOL nativeContentContainsWidget(GTK4NativeWindowDecorationView *view,GtkWidget *widget)
{
  if(!widget) return NO;
  if(view->_nativeContent && gtk_widget_is_ancestor(widget,view->_nativeContent)) return YES;
  for(GtkWidget *ancestor=widget;ancestor;ancestor=gtk_widget_get_parent(ancestor))
    if(g_object_get_data(G_OBJECT(ancestor),"appkit-native-scene")) return YES;
  return NO;
}
static BOOL nativeToolbarHasFocus(GTK4NativeWindowDecorationView *view)
{
  GtkWidget *focus = gtk_root_get_focus(GTK_ROOT(view->_host));
  return focus && ((view->_nativeToolbar && gtk_widget_is_ancestor(focus, view->_nativeToolbar))
    || (view->_nativeToolbarSearch && gtk_widget_is_ancestor(focus, view->_nativeToolbarSearch))
    || (view->_nativeToolbarSearchRows && gtk_widget_is_ancestor(focus, view->_nativeToolbarSearchRows))
    || focus==view->_appKitContent
    || nativeContentContainsWidget(view,focus));
}
static void toolbarItemReleased(gpointer item) { [(id)item release]; }
static void toolbarShowMenuAtWidget(NSMenu *menu, GtkWidget *anchor,
  const GdkRectangle *rect, NSWindow *owner)
{
  GtkNative *native = gtk_widget_get_native(anchor);
  GtkWidget *host = GTK_WIDGET(native);
  graphene_rect_t bounds;
  if (native && gtk_widget_compute_bounds(anchor, host, &bounds)) {
    if (rect) {
      bounds.origin.x += rect->x;
      bounds.origin.y += rect->y;
      bounds.size.width = rect->width;
      bounds.size.height = rect->height;
    }
    GdkSurface *surface = gtk_native_get_surface(native);
    int scale = gdk_surface_get_scale_factor(surface);
    double dx, dy; gtk_native_get_surface_transform(native, &dx, &dy);
    Display *display = gdk_x11_display_get_xdisplay(gdk_surface_get_display(surface));
    Window root = DefaultRootWindow(display), ignored;
    int x, y; XWindowAttributes attr;
    XGetWindowAttributes(display, root, &attr);
    XTranslateCoordinates(display, gdk_x11_surface_get_xid(surface), root,
      lround((dx + bounds.origin.x) * scale), lround((dy + bounds.origin.y) * scale), &x, &y, &ignored);
    GTK4ShowNativeMenu(menu, NSMakeRect(x, attr.height - y - bounds.size.height * scale,
      bounds.size.width * scale, bounds.size.height * scale), owner);
  }
}
static void toolbarClicked(GtkButton *button, gpointer data)
{
  NSToolbarItem *item = [(id)data retain];
  NSControl *control = (id)[item view];
  if ([control isKindOfClass:[NSButton class]]) {
    NSMenu *menu = [control menu];
    if (menu) {
      toolbarShowMenuAtWidget(menu, GTK_WIDGET(button), NULL, [control window]);
    } else [(NSButton *)control performClick:nil];
    [item release]; return;
  }
  NSToolbar *toolbar = [item toolbar];
  id delegate = [toolbar delegate];
  if ([delegate respondsToSelector:@selector(toolbarSelectableItemIdentifiers:)]
      && [[delegate toolbarSelectableItemIdentifiers:toolbar] containsObject:[item itemIdentifier]])
    [toolbar setSelectedItemIdentifier:[item itemIdentifier]];
  [NSApp sendAction:[item action] to:[item target] from:item];
  [item release];
}
static void toolbarSearchChanged(GtkEditable *entry, gpointer data)
{
  NSSearchField *field = (id)[[(NSToolbarItem *)data view] retain];
  NSString *text = [NSString stringWithUTF8String:gtk_editable_get_text(GTK_EDITABLE(entry))];
  if (![[field stringValue] isEqual:text]) {
    BOOL wasSearching = [[field stringValue] length] > 0, searching = [text length] > 0;
    [field setStringValue:text];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSControlTextDidChangeNotification object:field];
    [field sendAction:[field action] to:[field target]];
    id delegate = [field delegate];
    if (searching && !wasSearching && [delegate respondsToSelector:@selector(searchFieldDidStartSearching:)])
      [delegate searchFieldDidStartSearching:field];
    if (!searching && wasSearching && [delegate respondsToSelector:@selector(searchFieldDidEndSearching:)])
      [delegate searchFieldDidEndSearching:field];
  }
  [field release];
}
static void toolbarSearchIconReleased(GtkEntry *entry, GtkEntryIconPosition icon, gpointer data)
{
  if (icon == GTK_ENTRY_ICON_SECONDARY) {
    gtk_editable_set_text(GTK_EDITABLE(entry), "");
    return;
  }
  NSSearchField *field = (id)[(NSToolbarItem *)data view];
  NSMenu *template = [(NSSearchFieldCell *)[field cell] searchMenuTemplate];
  if (!template) return;
  NSMenu *menu = [[NSMenu alloc] initWithTitle:[template title]];
  [menu setAutoenablesItems:[template autoenablesItems]];
  [menu setDelegate:[template delegate]];
  for (NSMenuItem *item in [template itemArray]) {
    // These template tags are placeholders for the AppKit recent-search picker.
    NSInteger tag = [item tag];
    if (tag < NSSearchFieldRecentsTitleMenuItemTag || tag > NSSearchFieldNoRecentsMenuItemTag)
      [menu addItem:[[item copy] autorelease]];
  }
  GdkRectangle rect;
  gtk_entry_get_icon_area(entry, GTK_ENTRY_ICON_PRIMARY, &rect);
  toolbarShowMenuAtWidget(menu, GTK_WIDGET(entry), &rect, [field window]);
  [menu release];
}
static void toolbarSegmentClicked(GtkButton *button, gpointer data)
{
  NSToolbarItem *item = [(id)data retain];
  NSSegmentedControl *control = (id)[item view];
  NSInteger segment = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button), "appkit-segment"));
  if ([control trackingMode] == NSSegmentSwitchTrackingSelectAny)
    [control setSelected:![control isSelectedForSegment:segment] forSegment:segment];
  else [control setSelectedSegment:segment];
  [control sendAction:[control action] to:[control target]];
  [item release];
}
static int nativeToolbarIconSize(void)
{
  // GTK measurements are logical pixels. Only the backing texture is scaled.
  GtkWidget *image = gtk_image_new_from_icon_name("image-missing");
  g_object_ref_sink(image);
  gtk_image_set_icon_size(GTK_IMAGE(image), GTK_ICON_SIZE_NORMAL);
  int minimum, natural;
  gtk_widget_measure(image, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &natural, NULL, NULL);
  g_object_unref(image);
  return MAX(1, natural);
}
static GtkWidget *toolbarImage(NSImage *image, int scale, int iconSize)
{
  // Replace standard template bitmaps with semantically equivalent GTK
  // symbolic sources. Unknown names and missing theme icons keep their artwork.
  const char *symbol=GTK4NativeSymbolicIconForImage(image);
  if(symbol) {
    GtkWidget *widget=gtk_image_new_from_icon_name(symbol);
    gtk_image_set_pixel_size(GTK_IMAGE(widget),iconSize);
    return widget;
  }
  NSSize size = [image size];
  if (size.width <= 0 || size.height <= 0) return NULL;
  // Render the source at GTK's destination density. TIFFRepresentation can
  // freeze a PDF at its original (often 16-point) resolution before GTK scales it.
  NSCachedImageRep *canvas = [[NSCachedImageRep alloc]
    initWithSize:NSMakeSize(iconSize, iconSize)
    pixelsWide:iconSize * MAX(1, scale) pixelsHigh:iconSize * MAX(1, scale)
    depth:[[NSScreen mainScreen] depth] separate:YES alpha:YES];
  NSBitmapImageRep *rep = nil;
  [[[canvas window] contentView] lockFocus];
  @try {
    NSRect bounds = NSMakeRect(0, 0, iconSize, iconSize);
    NSRectFillUsingOperation(bounds, NSCompositeClear);
    [[NSColor blackColor] set];
    CGFloat fit = MIN(iconSize / size.width, iconSize / size.height);
    NSRect target = NSMakeRect((iconSize - size.width * fit) / 2,
      (iconSize - size.height * fit) / 2, size.width * fit, size.height * fit);
    [image drawInRect:target fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
    rep = [[[NSBitmapImageRep alloc] initWithFocusedViewRect:bounds] autorelease];
  } @finally {
    [[[canvas window] contentView] unlockFocus];
    [canvas release];
  }
  NSData *png = [rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
  if (!png) return NULL;
  GBytes *bytes = g_bytes_new([png bytes], [png length]);
  GdkTexture *texture = gdk_texture_new_from_bytes(bytes, NULL);
  g_bytes_unref(bytes);
  if (!texture) return NULL;
  GtkWidget *widget = gtk_image_new_from_paintable(GDK_PAINTABLE(texture));
  gtk_image_set_pixel_size(GTK_IMAGE(widget), iconSize);
  g_object_unref(texture);
  return widget;
}
static void hostActive(GObject *host, GParamSpec *spec, gpointer data)
{
  GTK4NativeWindowDecorationView *view = data;
  if (gtk_window_is_active(GTK_WINDOW(host)) && view->_child && !nativeToolbarHasFocus(view)) {
    NSWindow *window = [view window];
    if ([NSApp modalWindow] && [NSApp modalWindow] != window && ![window worksWhenModal]) return;
    [window makeKeyWindow];

  }
}

static void hostFocus(GObject *host, GParamSpec *spec, gpointer data)
{
  GTK4NativeWindowDecorationView *view = data;
  NSWindow *owner = [view window];
  if (!view->_child || !view->_parent || !gtk_widget_get_mapped(view->_host)
      || !nativeToolbarHasFocus(view)) return;
  if ([NSApp modalWindow] && [NSApp modalWindow] != owner && ![owner worksWhenModal]) return;
  [owner makeKeyWindow];
  Display *display = (Display *)[GSServerForWindow(owner) serverDevice];
  XSetInputFocus(display, view->_parent, RevertToParent, CurrentTime);
  XFlush(display);
}

// Preserve AppKit's Return default-action contract while GTK owns focus.
// GtkCheckButton otherwise consumes Return as its own toggle key binding.
static gboolean controlDefaultKey(GtkEventControllerKey *controller, guint keyval,
  guint keycode, GdkModifierType state, gpointer data)
{
  GTK4NativeWindowDecorationView *view = data;
  if ((keyval != GDK_KEY_Return && keyval != GDK_KEY_KP_Enter)
      || (state & (GDK_CONTROL_MASK | GDK_ALT_MASK | GDK_SUPER_MASK | GDK_META_MASK))) return FALSE;
  GtkWidget *focus = gtk_root_get_focus(GTK_ROOT(view->_host));
  if (!nativeContentContainsWidget(view,focus)) return FALSE;
  // Native text entries retain their own activate signal and editing action.
  for (GtkWidget *widget = focus; widget && widget != view->_nativeContent; widget = gtk_widget_get_parent(widget))
    if (GTK_IS_EDITABLE(widget) || GTK_IS_TEXT_VIEW(widget) || GTK_IS_POPOVER(widget)
        || (widget==focus && g_object_get_data(G_OBJECT(widget),"appkit-custom-wrapper"))) return FALSE;
  GtkWidget *button = gtk_window_get_default_widget(GTK_WINDOW(view->_host));
  return button && gtk_widget_is_sensitive(button) && gtk_widget_get_mapped(button)
    ? gtk_widget_activate(button) : FALSE;
}

@implementation GTK4NativeWindowDecorationView
+ (void)offsets:(float *)l :(float *)r :(float *)t :(float *)b forStyleMask:(NSUInteger)style
{
  if (!hostedStyle(style)) {
    [GSBackendWindowDecorationView offsets:l :r :t :b forStyleMask:style];
    return;
  }
  *l = *r = *b = 0;
  *t = nativeTitleHeight() * nativeDisplayScale();
}
+ (CGFloat)minFrameWidthWithTitle:(NSString *)title styleMask:(NSUInteger)style
{
  return hostedStyle(style) ? 240 * nativeDisplayScale() : 0;
}
+ (id)newWindowDecorationViewWithFrame:(NSRect)frame window:(NSWindow *)window
{
  if (!hostedStyle([window styleMask]))
    return (id)[[GSBackendWindowDecorationView alloc] initWithFrame:frame window:window];
  return [[self alloc] initWithFrame:frame window:window];
}
- (id)initWithFrame:(NSRect)frame window:(NSWindow *)owner
{
  if ((self = [super initWithFrame:frame window:owner])) {
    _host = gtk_window_new();
    g_object_ref_sink(_host);
    gtk_window_set_title(GTK_WINDOW(_host), [[owner title] UTF8String]);
    gtk_window_set_deletable(GTK_WINDOW(_host), ([owner styleMask] & NSClosableWindowMask) != 0);
    gtk_window_set_resizable(GTK_WINDOW(_host), ([owner styleMask] & NSResizableWindowMask) != 0);
    _header = gtk_header_bar_new();
    gtk_widget_add_css_class(_header, "default-decoration");
    gtk_window_set_titlebar(GTK_WINDOW(_host), _header);
    char *layout = NULL;
    g_object_get(gtk_settings_get_default(), "gtk-decoration-layout", &layout, NULL);
    if (layout) {
      char **sides = g_strsplit(layout, ":", 2);
      GString *filtered = g_string_new("");
      for (int side = 0; sides[side]; side++) {
        if (side) g_string_append_c(filtered, ':');
        char **controls = g_strsplit(sides[side], ",", -1);
        BOOL first = YES;
        for (int i = 0; controls[i]; i++) {
          if (!strcmp(controls[i], "minimize") && !([owner styleMask] & NSMiniaturizableWindowMask)) continue;
          if (!strcmp(controls[i], "maximize") && !([owner styleMask] & NSResizableWindowMask)) continue;
          if (!strcmp(controls[i], "close") && !([owner styleMask] & NSClosableWindowMask)) continue;
          if (!first) g_string_append_c(filtered, ',');
          g_string_append(filtered, controls[i]); first = NO;
        }
        g_strfreev(controls);
      }
      gtk_header_bar_set_decoration_layout(GTK_HEADER_BAR(_header), filtered->str);
      g_string_free(filtered, TRUE);
      g_strfreev(sides);
      g_free(layout);
    }
    // GTK composes the entire content. Unadapted AppKit drawing is a custom
    // GTK node below native controls, never an overlapping X11 child window.
    _nativeContent = gtk_fixed_new();
    _nativeTables = [[NSHashTable weakObjectsHashTable] retain];
    _nativeControls = [[GTK4NativeControls alloc] initWithHost:self];
    GtkWidget *content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    _nativeToolbarSearchRows = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_box_append(GTK_BOX(content), _nativeToolbarSearchRows);
    _nativeContentOverlay = gtk_overlay_new();
    gtk_widget_set_vexpand(_nativeContentOverlay, TRUE);
    gtk_box_append(GTK_BOX(content), _nativeContentOverlay);
    _nativeBackground = gtk_box_new(GTK_ORIENTATION_VERTICAL,0);
    gtk_widget_add_css_class(_nativeBackground,"background");
    gtk_overlay_set_child(GTK_OVERLAY(_nativeContentOverlay), _nativeBackground);
    CGFloat factor=owner.userSpaceScaleFactor/MAX(1,gtk_widget_get_scale_factor(_host));
    _appKitContent=GTK4NativeWindowContentNew(self,factor);
    _appKitClip=GTK4NativeClipNew(_appKitContent);
    gtk_fixed_put(GTK_FIXED(_nativeContent),_appKitClip,0,0);
    // GtkFixed measures its children's explicit requests. Keep a previous
    // viewport allocation from becoming a minimum for the next window size.
    // The zero-minimum container allocates the fixed layer at GTK's live size.
    GtkWidget *nativeViewport=GTK4NativeClipNewFilling(_nativeContent);
    gtk_overlay_add_overlay(GTK_OVERLAY(_nativeContentOverlay), nativeViewport);
    // Native peers follow AppKit's pane allocation without imposing the last
    // allocation as a new minimum size on the entire GTK window.
    gtk_overlay_set_measure_overlay(GTK_OVERLAY(_nativeContentOverlay), nativeViewport, FALSE);
    gtk_window_set_child(GTK_WINDOW(_host), content);
    gtk_widget_add_css_class(_host, "gnustep-native-window");
    GtkEventController *defaultKeys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(defaultKeys, GTK_PHASE_CAPTURE);
    g_signal_connect(defaultKeys, "key-pressed", G_CALLBACK(controlDefaultKey), self);
    gtk_widget_add_controller(_host, defaultKeys);
    g_signal_connect(_host, "map", G_CALLBACK(GTK4NativeRoundWindowCorners), NULL);
    g_signal_connect(_host, "close-request", G_CALLBACK(hostClose), self);
    g_signal_connect(_host, "notify::is-active", G_CALLBACK(hostActive), self);
    g_signal_connect(_host, "notify::focus-widget", G_CALLBACK(hostFocus), self);
  }
  return self;
}
// Unsupported custom views retain the normal AppKit toolbar below the header.
- (BOOL)canHostToolbar
{
  if (!hasToolbar) return NO;
  for (NSToolbarItem *item in [[window toolbar] items]) {
    NSView *view = [item view];
    if ([view isKindOfClass:[NSPopUpButton class]]) {
      if (![GTK4NativeView supportsView:view]) return NO;
    } else if (view && ![view isKindOfClass:[NSSearchField class]]
               && ![view isKindOfClass:[NSButton class]]
               && ![view isKindOfClass:[NSSegmentedControl class]]) return NO;
  }
  return YES;
}
- (void)updateNativeToolbar
{
  if (!_host || _updatingToolbar) return;
  _updatingToolbar = YES;
  @try {
    NSToolbar *toolbar = [window toolbar];
    BOOL native = [self canHostToolbar];
    NSMutableArray *signature = [NSMutableArray arrayWithObjects:
      [NSNumber numberWithBool:native], [NSNumber numberWithInteger:[toolbar displayMode]],
      [NSNumber numberWithInteger:[toolbar sizeMode]],
      [NSNumber numberWithInt:gtk_widget_get_scale_factor(_host)], nil];
    if (native) for (NSToolbarItem *item in [toolbar items]) {
      NSView *view = [item view];
      BOOL hasSearchOptions = [view isKindOfClass:[NSSearchField class]]
        && [(NSSearchFieldCell *)[(NSSearchField *)view cell] searchMenuTemplate] != nil;
      [signature addObject:[NSArray arrayWithObjects:item, [NSNumber numberWithBool:hasSearchOptions], [item label] ?: @"",
        [item toolTip] ?: @"", [NSValue valueWithPointer:[item image]],
        [NSValue valueWithPointer:[item view]], nil]];
    }
    BOOL toolbarChanged = ![_toolbarSignature isEqual:signature];
    BOOL previousNative = _nativeToolbar != NULL;
    BOOL hadSignature = _toolbarSignature != nil;
    if (toolbarChanged) {
      // Decoration-only padding stacks with normal header-control margins.
      // Use the ordinary GTK header style while it hosts toolbar controls.
      if (native) gtk_widget_remove_css_class(_header, "default-decoration");
      else gtk_widget_add_css_class(_header, "default-decoration");
      [_toolbarSignature release]; _toolbarSignature = [signature copy];
      for (GTK4NativeView *bridge in _toolbarSelectionBridges) [bridge invalidate];
      [_toolbarSelectionBridges removeAllObjects];
      if (_nativeToolbar) {
        gtk_header_bar_remove(GTK_HEADER_BAR(_header), _nativeToolbar);
        gtk_header_bar_remove(GTK_HEADER_BAR(_header), _nativeToolbarSearch);
        GtkWidget *row;
        while ((row = gtk_widget_get_first_child(_nativeToolbarSearchRows)))
          gtk_box_remove(GTK_BOX(_nativeToolbarSearchRows), row);
        _nativeToolbar = _nativeToolbarItems = _nativeToolbarSearch = _nativeToolbarSelections = _toolbarOverflow = NULL;
      }
      if (native) {
        int iconSize = nativeToolbarIconSize();
        // Keep the original flat-icon footprint while insetting its artwork.
        // GTK's image-button class still supplies the surrounding button padding.
        int flatIconSize = [toolbar sizeMode] == NSToolbarSizeModeSmall
          ? iconSize : (int)lround(iconSize * 1.25);
        int flatIconPadding = [toolbar sizeMode] == NSToolbarSizeModeSmall ? 0
          : MAX(0, ((int)lround(iconSize * 1.5) - flatIconSize) / 2);
        _nativeToolbar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
        gtk_widget_set_hexpand(_nativeToolbar, TRUE);
        GTK4NativeSetTooltip(_nativeToolbar, [[window title] UTF8String]);
        _nativeToolbarItems = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
        _nativeToolbarSearch = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
        BOOL pinLeadingActions = NO;
        for (NSToolbarItem *item in [toolbar items])
          if ([[item view] isKindOfClass:[NSPopUpButton class]]) { pinLeadingActions = YES; break; }
        GtkWidget *scroller = gtk_scrolled_window_new();
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroller), GTK_POLICY_EXTERNAL, GTK_POLICY_NEVER);
        gtk_widget_set_hexpand(scroller, TRUE);
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroller), _nativeToolbarItems);
        // Keep selection controls and their leading actions outside overflow.
        if (pinLeadingActions) {
          _nativeToolbarSelections = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
          gtk_box_append(GTK_BOX(_nativeToolbar), _nativeToolbarSelections);
        }
        gtk_box_append(GTK_BOX(_nativeToolbar), scroller);
        _toolbarOverflow = gtk_menu_button_new();
        gtk_menu_button_set_icon_name(GTK_MENU_BUTTON(_toolbarOverflow), "view-more-symbolic");
        GTK4NativeSetTooltip(_toolbarOverflow, "More toolbar actions");
        GtkWidget *popover = gtk_popover_new();
        GtkWidget *overflowItems = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
        gtk_popover_set_child(GTK_POPOVER(popover), overflowItems);
        gtk_menu_button_set_popover(GTK_MENU_BUTTON(_toolbarOverflow), popover);
        gtk_box_append(GTK_BOX(_nativeToolbar), _toolbarOverflow);
        for (NSToolbarItem *item in [toolbar items]) {
          NSString *identifier = [item itemIdentifier];
          GtkWidget *widget;
          if ([identifier isEqual:NSToolbarSpaceItemIdentifier] || [identifier isEqual:NSToolbarFlexibleSpaceItemIdentifier]) {
            widget = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
            gtk_widget_set_size_request(widget, 12, -1);
            gtk_widget_set_hexpand(widget, [identifier isEqual:NSToolbarFlexibleSpaceItemIdentifier]);
          } else if ([identifier isEqual:NSToolbarSeparatorItemIdentifier]
                     || [identifier isEqual:@"NSToolbarSidebarTrackingSeparatorItemIdentifier"]
                     || (![item view] && ![item image] && ![item action])) {
            widget = gtk_separator_new(GTK_ORIENTATION_VERTICAL);
          } else if ([[item view] isKindOfClass:[NSPopUpButton class]]) {
            pinLeadingActions = NO;
            CGFloat scale = [window userSpaceScaleFactor] / MAX(1,gtk_widget_get_scale_factor(_host));
            GTK4NativeView *bridge = [[GTK4NativeView alloc] initWithView:[item view] scale:scale];
            if (!bridge) continue;
            if (!_toolbarSelectionBridges) _toolbarSelectionBridges = [NSMutableArray new];
            [_toolbarSelectionBridges addObject:bridge];
            widget = [bridge widget];
            [bridge release];
            gtk_box_append(GTK_BOX(_nativeToolbarSelections), widget);
            continue;
          } else if ([[item view] isKindOfClass:[NSSegmentedControl class]]) {
            NSSegmentedControl *control = (id)[item view];
            widget = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
            gtk_widget_add_css_class(widget, "linked");
            for (NSInteger segment = 0; segment < [control segmentCount]; segment++) {
              GtkWidget *part = gtk_toggle_button_new();
              GtkWidget *image = [control imageForSegment:segment] ? toolbarImage([control imageForSegment:segment], gtk_widget_get_scale_factor(_host), iconSize) : NULL;
              if (image) gtk_button_set_child(GTK_BUTTON(part), image);
              else gtk_button_set_label(GTK_BUTTON(part), [[control labelForSegment:segment] UTF8String]);
              GTK4NativeSetTooltip(part, [[control labelForSegment:segment] UTF8String]);
              g_object_set_data(G_OBJECT(part), "appkit-segment", GINT_TO_POINTER(segment));
              g_signal_connect(part, "clicked", G_CALLBACK(toolbarSegmentClicked), item);
              gtk_box_append(GTK_BOX(widget), part);
            }
          } else if ([[item view] isKindOfClass:[NSSearchField class]]) {
            NSSearchField *field = (id)[item view];
            BOOL hasOptions = [(NSSearchFieldCell *)[field cell] searchMenuTemplate] != nil;
            GtkWidget *entry = hasOptions ? gtk_entry_new() : gtk_search_entry_new();
            if (hasOptions) {
              gtk_widget_add_css_class(entry, "search");
              gtk_entry_set_icon_from_icon_name(GTK_ENTRY(entry), GTK_ENTRY_ICON_PRIMARY, "system-search-symbolic");
              gtk_entry_set_icon_activatable(GTK_ENTRY(entry), GTK_ENTRY_ICON_PRIMARY, TRUE);
              gtk_entry_set_icon_tooltip_text(GTK_ENTRY(entry), GTK_ENTRY_ICON_PRIMARY,
                [NSLocalizedString(@"Search Options", @"Search field menu") UTF8String]);
              gtk_entry_set_icon_from_icon_name(GTK_ENTRY(entry), GTK_ENTRY_ICON_SECONDARY, "edit-clear-symbolic");
              gtk_entry_set_icon_activatable(GTK_ENTRY(entry), GTK_ENTRY_ICON_SECONDARY, TRUE);
              gtk_entry_set_icon_tooltip_text(GTK_ENTRY(entry), GTK_ENTRY_ICON_SECONDARY,
                [NSLocalizedString(@"Clear Search", @"Search field clear button") UTF8String]);
              g_signal_connect(entry, "icon-release", G_CALLBACK(toolbarSearchIconReleased), item);
            }
            gtk_widget_set_size_request(entry, 120, -1);
            gtk_editable_set_text(GTK_EDITABLE(entry), [[(NSSearchField *)[item view] stringValue] UTF8String]);
            g_object_set_data_full(G_OBJECT(entry), "appkit-search-item", [item retain], toolbarItemReleased);
            g_signal_connect(entry, hasOptions ? "changed" : "search-changed", G_CALLBACK(toolbarSearchChanged), item);
            widget = entry;
            if ([item isKindOfClass:[NSSearchToolbarItem class]]) {
              GtkWidget *bar = gtk_search_bar_new();
              gtk_search_bar_set_child(GTK_SEARCH_BAR(bar), entry);
              gtk_box_append(GTK_BOX(_nativeToolbarSearchRows), bar);

              widget = gtk_toggle_button_new();
              gtk_button_set_icon_name(GTK_BUTTON(widget), "system-search-symbolic");
              gtk_widget_add_css_class(widget, "flat");
              gtk_accessible_update_property(GTK_ACCESSIBLE(widget), GTK_ACCESSIBLE_PROPERTY_LABEL,
                [[item label] length] ? [[item label] UTF8String] : [NSLocalizedString(@"Search", @"Toolbar search") UTF8String], -1);
              g_object_bind_property(widget, "active", bar, "search-mode-enabled", G_BINDING_BIDIRECTIONAL);
              g_object_set_data_full(G_OBJECT(widget), "appkit-search-entry", g_object_ref(entry), g_object_unref);
            }
          } else {
            widget = gtk_button_new();
            gtk_widget_add_css_class(widget, "flat");
            GtkWidget *contents = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
            NSImage *image = [item image];
            if (!image && [[item view] isKindOfClass:[NSButton class]]) image = [(NSButton *)[item view] image];
            BOOL labelOnly = [toolbar displayMode] == NSToolbarDisplayModeLabelOnly;
            GtkWidget *icon = image && !labelOnly ? toolbarImage(image, gtk_widget_get_scale_factor(_host), flatIconSize) : NULL;
            if (icon && !labelOnly) {
              gtk_widget_set_margin_start(icon, flatIconPadding);
              gtk_widget_set_margin_end(icon, flatIconPadding);
              gtk_widget_set_margin_top(icon, flatIconPadding);
              gtk_widget_set_margin_bottom(icon, flatIconPadding);
              gtk_box_append(GTK_BOX(contents), icon);
              if ([toolbar displayMode] != NSToolbarDisplayModeIconAndLabel)
                gtk_widget_add_css_class(widget, "image-button");
            }
            if (!icon || labelOnly || [toolbar displayMode] == NSToolbarDisplayModeIconAndLabel)
              gtk_box_append(GTK_BOX(contents), gtk_label_new([[item label] UTF8String]));
            gtk_button_set_child(GTK_BUTTON(widget), contents);
            g_signal_connect(widget, "clicked", G_CALLBACK(toolbarClicked), item);
          }
          g_object_set_data_full(G_OBJECT(widget), "appkit-toolbar-item", [item retain], toolbarItemReleased);
          GTK4NativeSetTooltip(widget, [([item toolTip] ?: [item label]) UTF8String]);
          GtkWidget *group = [[item view] isKindOfClass:[NSSearchField class]] ? _nativeToolbarSearch
            : pinLeadingActions ? _nativeToolbarSelections : _nativeToolbarItems;
          gtk_box_append(GTK_BOX(group), widget);
          if (group == _nativeToolbarItems && GTK_IS_BUTTON(widget)) {
            GtkWidget *overflowItem = gtk_button_new_with_label([[item label] UTF8String]);
            gtk_widget_add_css_class(overflowItem, "flat");
            g_object_set_data_full(G_OBJECT(overflowItem), "appkit-toolbar-item", [item retain], toolbarItemReleased);
            g_signal_connect(overflowItem, "clicked", G_CALLBACK(toolbarClicked), item);
            g_signal_connect_swapped(overflowItem, "clicked", G_CALLBACK(gtk_popover_popdown), popover);
            gtk_box_append(GTK_BOX(overflowItems), overflowItem);
          }
        }
        // Keep GTK's centered title widget; toolbar controls occupy its start side.
        gtk_header_bar_pack_start(GTK_HEADER_BAR(_header), _nativeToolbar);
        gtk_header_bar_pack_end(GTK_HEADER_BAR(_header), _nativeToolbarSearch);
      }
    }
    // CSS changes settle on GTK's next frame. Re-measure after GLib has run
    // rather than retaining the pre-change header height until the next reload.
    CGFloat previous = _toolbarExtraHeight;
    int minimum, natural;
    gtk_widget_measure(_header, GTK_ORIENTATION_VERTICAL, -1, &minimum, &natural, NULL, NULL);
    _toolbarExtraHeight = native ? MAX(0, natural - nativeTitleHeight()) : 0;
    CGFloat difference = _toolbarExtraHeight - previous;
    if (toolbarChanged && hadSignature && hasToolbar && previousNative != native)
      difference += (native ? -1 : 1) * [[toolbar _toolbarView] _heightFromLayout];
    if (difference) [self changeWindowHeight:difference];
    // Keep AppKit's content below the search row as GTK reveals it.
    CGFloat searchHeight = native ? gtk_widget_get_height(_nativeToolbarSearchRows)
      * gtk_widget_get_scale_factor(_host) / MAX(0.001, [window userSpaceScaleFactor]) : 0;
    BOOL searchHeightChanged = searchHeight != _toolbarSearchHeight;
    _toolbarSearchHeight = searchHeight;
    if (toolbarChanged || difference || searchHeightChanged) [self layout];
    if (_nativeToolbar && g_get_monotonic_time() >= _toolbarValidationTime) {
      _toolbarValidationTime = g_get_monotonic_time() + 250000;
      for (NSToolbarItem *item in [toolbar items])
        if ([item autovalidates] && [item action]) [item validate];
    }
    for (GTK4NativeView *bridge in _toolbarSelectionBridges) [bridge synchronize];
    if (_nativeToolbar) {
      int minimum, natural;
      gtk_widget_measure(_nativeToolbarItems, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &natural, NULL, NULL);
      GtkWidget *scroller = gtk_widget_get_first_child(_nativeToolbar);
      int available = gtk_widget_get_width(scroller);
      if (gtk_widget_get_visible(_toolbarOverflow)) available += gtk_widget_get_width(_toolbarOverflow) + 6;
      gtk_widget_set_visible(_toolbarOverflow, natural > available && available > 0);
    }
    if (_toolbarOverflow) {
      GtkWidget *popover = GTK_WIDGET(gtk_menu_button_get_popover(GTK_MENU_BUTTON(_toolbarOverflow)));
      GtkWidget *box = gtk_popover_get_child(GTK_POPOVER(popover));
      for (GtkWidget *widget = gtk_widget_get_first_child(box); widget; widget = gtk_widget_get_next_sibling(widget)) {
        NSToolbarItem *item = g_object_get_data(G_OBJECT(widget), "appkit-toolbar-item");
        gtk_widget_set_sensitive(widget, [item isEnabled]);
      }
    }
    GtkWidget *itemBoxes[] = {_nativeToolbarItems, _nativeToolbarSearch, _nativeToolbarSelections};
    for (int box = 0; box < G_N_ELEMENTS(itemBoxes); box++) {
    if (itemBoxes[box]) for (GtkWidget *widget = gtk_widget_get_first_child(itemBoxes[box]); widget; widget = gtk_widget_get_next_sibling(widget)) {
      NSToolbarItem *item = g_object_get_data(G_OBJECT(widget), "appkit-toolbar-item");
      if ([item action] || [item view]) gtk_widget_set_sensitive(widget, [item isEnabled]);
      if ([[item view] isKindOfClass:[NSControl class]]) gtk_widget_set_sensitive(widget, [(NSControl *)[item view] isEnabled]);
      if ([[item view] isKindOfClass:[NSSegmentedControl class]]) {
        NSSegmentedControl *control = (id)[item view];
        NSInteger segment = 0;
        for (GtkWidget *part = gtk_widget_get_first_child(widget); part; part = gtk_widget_get_next_sibling(part), segment++) {
          gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(part), [control trackingMode] != NSSegmentSwitchTrackingMomentary && [control isSelectedForSegment:segment]);
          gtk_widget_set_sensitive(part, [control isEnabledForSegment:segment]);
        }
      }
      GtkWidget *searchEntry = GTK_IS_EDITABLE(widget) ? widget
        : g_object_get_data(G_OBJECT(widget), "appkit-search-entry");
      if (searchEntry && !nativeToolbarHasFocus(self)) {
        const char *text = [[(NSSearchField *)[item view] stringValue] UTF8String];
        if (strcmp(gtk_editable_get_text(GTK_EDITABLE(searchEntry)), text ?: ""))
          gtk_editable_set_text(GTK_EDITABLE(searchEntry), text ?: "");
      }
    }
    }
  } @finally { _updatingToolbar = NO; }
}
- (void)layout
{
  BOOL native = [self canHostToolbar];
  BOOL saved = hasToolbar;
  if (native) hasToolbar = NO;
  [super layout];
  hasToolbar = saved;
  if (native) {
    [[[window toolbar] _toolbarView] setHidden:YES];
    for (NSView *view in [self subviews])
      if (view == [window contentView]) {
        NSRect frame = [view frame]; frame.size.height = MAX(0, frame.size.height - _toolbarExtraHeight - _toolbarSearchHeight);
        [view setFrame:frame];
      } else if ([view isKindOfClass:[NSMenuView class]]) {
        NSPoint origin = [view frame].origin; origin.y -= _toolbarExtraHeight + _toolbarSearchHeight; [view setFrameOrigin:origin];
      } else if (view == [self titlebarAccessoryArea]) {
        NSPoint origin = [view frame].origin; origin.y -= _toolbarExtraHeight + _toolbarSearchHeight; [view setFrameOrigin:origin];
      }
  } else [[[window toolbar] _toolbarView] setHidden:NO];
}
- (NSRect)contentRectForFrameRect:(NSRect)rect styleMask:(NSUInteger)style
{
  NSRect result = [super contentRectForFrameRect:rect styleMask:style];
  if ([self canHostToolbar]) result.size.height += [[[window toolbar] _toolbarView] _heightFromLayout] - _toolbarExtraHeight;
  return result;
}
- (NSRect)frameRectForContentRect:(NSRect)rect styleMask:(NSUInteger)style
{
  if ([self canHostToolbar]) rect.size.height -= [[[window toolbar] _toolbarView] _heightFromLayout] - _toolbarExtraHeight;
  return [super frameRectForContentRect:rect styleMask:style];
}
- (void)addToolbarView:(GSToolbarView *)view
{
  if (!hasToolbar) {
    hasToolbar = YES;
    if ([self canHostToolbar]) {
      [_toolbarSignature release]; _toolbarSignature = nil;
      [self addSubview:view]; [view setHidden:YES];
      [self updateNativeToolbar]; [self layout];
      return;
    }
    hasToolbar = NO;
  }
  [super addToolbarView:view];
}
- (void)removeToolbarView:(GSToolbarView *)view
{
  if (_nativeToolbar) {
    hasToolbar = NO; [view removeFromSuperviewWithoutNeedingDisplay]; [view setHidden:NO];
    [self updateNativeToolbar]; [self layout];
  } else [super removeToolbarView:view];
}
- (void)adjustToolbarView:(GSToolbarView *)view
{
  if (_nativeToolbar) [self updateNativeToolbar];
  else [super adjustToolbarView:view];
}
- (NSUInteger)backendWindowStyleMask { return NSBorderlessWindowMask; }
- (void)setTitle:(NSString *)title
{
  [super setTitle:title];
  if (_host) {
    NSString *nativeTitle = documentEdited ? [title stringByAppendingString:@" •"] : title;
    gtk_window_set_title(GTK_WINDOW(_host), [nativeTitle UTF8String]);
    [self setSubtitle:[window subtitle]];
    if (_nativeToolbar) GTK4NativeSetTooltip(_nativeToolbar, [nativeTitle UTF8String]);
  }
}
- (void)setSubtitle:(NSString *)subtitle
{
  if (![subtitle length]) { gtk_header_bar_set_title_widget(GTK_HEADER_BAR(_header),NULL); return; }
  GtkWidget *box=gtk_box_new(GTK_ORIENTATION_VERTICAL,0);
  GtkWidget *title=gtk_label_new(gtk_window_get_title(GTK_WINDOW(_host)));
  gtk_widget_add_css_class(title,"title");
  gtk_label_set_ellipsize(GTK_LABEL(title),PANGO_ELLIPSIZE_END);
  GtkWidget *detail=gtk_label_new([subtitle UTF8String]);
  gtk_widget_add_css_class(detail,"subtitle");
  gtk_label_set_ellipsize(GTK_LABEL(detail),PANGO_ELLIPSIZE_END);
  gtk_box_append(GTK_BOX(box),title); gtk_box_append(GTK_BOX(box),detail);
  gtk_header_bar_set_title_widget(GTK_HEADER_BAR(_header),box);
}
- (void)setDocumentEdited:(BOOL)edited
{
  [super setDocumentEdited:edited];
  NSString *title = [window title];
  if (edited) title = [title stringByAppendingString:@" •"];
  gtk_window_set_title(GTK_WINDOW(_host), [title UTF8String]);
  [self setSubtitle:[window subtitle]];
}
- (void)setWindowNumber:(int)number
{
  if (!number && _child) {
    [_hostTimer invalidate];
    _hostTimer = nil;
    Display *display = (Display *)[GSServerForWindow(window) serverDevice];
    XUnmapWindow(display, _child);
    XSync(display, False);
    _child = 0;
    _parent = 0;
    _lastGeometry = NSZeroRect;
    _wasMinimized = _sawNativeNormal = NO;
    gtk_widget_set_visible(_host, FALSE);
  }
  [super setWindowNumber:number];
  if (number && !_child) {
    GSDisplayServer *server = GSServerForWindow(window);
    _child = (unsigned long)[server windowDevice:number];
    gtk_widget_realize(_host);
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(_host));
    _parent = gdk_x11_surface_get_xid(surface);
    Display *display = (Display *)[server serverDevice];
    setApplicationIcon(display, _parent);
    copyApplicationProperty(display, _child, _parent, "WM_CLASS");
    XUnmapWindow(display,_child);
    XSync(display, False);
    _hostTimer = [NSTimer timerWithTimeInterval:0.01 target:self
      selector:@selector(synchronizeNativeWindow:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_hostTimer forMode:NSRunLoopCommonModes];
    [[NSRunLoop mainRunLoop] addTimer:_hostTimer forMode:NSModalPanelRunLoopMode];
    [[NSRunLoop mainRunLoop] addTimer:_hostTimer forMode:NSEventTrackingRunLoopMode];
    [self placeNativeWindow:[window frame]];
  }
}
- (BOOL)placeNativeWindow:(NSRect)frame
{
  if (!_host || !_parent) return NO;
  CGFloat scale = gdk_surface_get_scale_factor(gtk_native_get_surface(GTK_NATIVE(_host)));
  GtkBorder border, padding;
  gtk_style_context_get_border(gtk_widget_get_style_context(_host), &border);
  gtk_style_context_get_padding(gtk_widget_get_style_context(_host), &padding);
  gtk_window_set_default_size(GTK_WINDOW(_host), MAX(1, lround(frame.size.width / scale) + border.left + border.right + padding.left + padding.right),
    MAX(1, lround(frame.size.height / scale) + border.top + border.bottom + padding.top + padding.bottom));
  double dx, dy;
  gtk_native_get_surface_transform(GTK_NATIVE(_host), &dx, &dy);
  Display *display = (Display *)[GSServerForWindow(window) serverDevice];
  XWindowAttributes root;
  XGetWindowAttributes(display, DefaultRootWindow(display), &root);
  XMoveWindow(display, _parent, lround(frame.origin.x - dx * scale),
    lround(root.height - NSMaxY(frame) - dy * scale));
  XFlush(display);
  NSRect old = [window frame];
  if (!NSEqualRects(old, frame)) {
    BOOL resized = !NSEqualSizes(old.size, frame.size);
    NSEvent *event = [NSEvent otherEventWithType:NSAppKitDefined location:frame.origin
      modifierFlags:0 timestamp:0 windowNumber:[window windowNumber] context:nil
      subtype:resized ? GSAppKitWindowResized : GSAppKitWindowMoved
      data1:resized ? frame.size.width : frame.origin.x
      data2:resized ? frame.size.height : frame.origin.y];
    [window sendEvent:event];
  }
  return YES;
}
static NSMenuView *hostedMenuView(NSView *decoration)
{
  for (NSView *view in decoration.subviews)
    if ([view isKindOfClass:[NSMenuView class]]) return (NSMenuView *)view;
  return nil;
}
// Lines the GTK menu bar up with AppKit's menu strip, using the same mapping
// as the native controls.
- (void)placeNativeMainMenu
{
  NSMenuView *menu = hostedMenuView(self);
  graphene_rect_t body;
  if (!_mainMenuBar || !menu || !gtk_widget_compute_bounds(_nativeContent, _host, &body)) return;
  CGFloat factor = [window userSpaceScaleFactor] / MAX(1, gtk_widget_get_scale_factor(_host));
  NSRect frame = [menu frame], bounds = [self bounds];
  CGFloat top = ([self isFlipped] ? NSMinY(frame) - NSMinY(bounds) : NSMaxY(bounds) - NSMaxY(frame)) * factor - body.origin.y;
  gtk_widget_set_margin_top(GTK4NativeMainMenuBarWidget(_mainMenuBar), MAX(0, lround(top)));
}
- (void)setNativeMainMenu:(NSMenu *)menu
{
  if (!_host) return;
  if (!menu) {
    if (_mainMenuBar) {
      gtk_overlay_remove_overlay(GTK_OVERLAY(_nativeContentOverlay), GTK4NativeMainMenuBarWidget(_mainMenuBar));
      [_mainMenuBar release]; _mainMenuBar = nil;
    }
    return;
  }
  if (!_mainMenuBar) {
    _mainMenuBar = GTK4NativeMainMenuBarNew();
    GtkWidget *bar = GTK4NativeMainMenuBarWidget(_mainMenuBar);
    // AppKit keeps laying out its menu view, sized to GTK's menu bar height.
    // The native bar covers that strip.
    gtk_widget_set_valign(bar, GTK_ALIGN_START);
    gtk_widget_set_halign(bar, GTK_ALIGN_FILL);
    gtk_overlay_add_overlay(GTK_OVERLAY(_nativeContentOverlay), bar);
  }
  GTK4NativeMainMenuBarSetMenu(_mainMenuBar, menu);
  [hostedMenuView(self) setHidden:YES];
  [self placeNativeMainMenu];
}
- (BOOL)orderNativeWindow:(NSInteger)place relativeTo:(NSInteger)other
{
  if (!_child) return NO;
  Display *display = (Display *)[GSServerForWindow(window) serverDevice];
  _wantedVisible = place != NSWindowOut;
  if (place == NSWindowOut) {
    gtk_widget_set_visible(_host, FALSE);
    XUnmapWindow(display, _child);
  } else {
    NSWindow *owner = [window sheetParent] ?: [window parentWindow];
    if (!owner && [NSApp modalWindow] == window && [NSApp mainWindow] != window) owner = [NSApp mainWindow];
    gtk_window_set_transient_for(GTK_WINDOW(_host), GTK4NativeHostForWindow(owner));
    gtk_window_set_modal(GTK_WINDOW(_host), [NSApp modalWindow] == window || [window sheetParent] != nil);
    gtk_window_present(GTK_WINDOW(_host));
    // GTK applies its default icon while mapping. Replace it afterwards.
    setApplicationIcon((Display *)[GSServerForWindow(window) serverDevice], _parent);
    copyApplicationProperty((Display *)[GSServerForWindow(window) serverDevice], _child, _parent, "WM_CLASS");
    // Map the child only after GTK has allocated and painted its host.
    // Mapping an unshaped child first can occlude GTK's initial frame clock.
    if (other > 0) {
      GtkWindow *sibling = GTK4NativeHostForWindow([NSApp windowWithWindowNumber:other]);
      if (sibling) {
        Window siblingID = gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(sibling)));
        XEvent request = {0};
        request.xclient.type = ClientMessage;
        request.xclient.window = _parent;
        request.xclient.message_type = XInternAtom(display, "_NET_RESTACK_WINDOW", False);
        request.xclient.format = 32;
        request.xclient.data.l[0] = 1;
        request.xclient.data.l[1] = siblingID;
        request.xclient.data.l[2] = place == NSWindowBelow ? Below : Above;
        XSendEvent(display, DefaultRootWindow(display), False,
          SubstructureRedirectMask | SubstructureNotifyMask, &request);
      }
    } else if (place == NSWindowBelow) XLowerWindow(display, _parent);
    [self synchronizeNativeWindow:nil];
  }
  XFlush(display);
  return YES;
}
- (void)focusAppKitContent
{
  if (!_appKitContent || !gtk_widget_get_mapped(_host)) return;
  if (![window isKeyWindow] && !gtk_window_is_active(GTK_WINDOW(_host))) return;
  if ([NSApp modalWindow] && [NSApp modalWindow] != window && ![window worksWhenModal]) return;
  // A responder inside an island, such as the field editor of a field drawn
  // by AppKit, takes its keys through the island's widget.
  id responder = [window firstResponder];
  if ([responder isKindOfClass:[NSView class]])
    for (NSView *view = [(NSView *)responder superview]; view && view != self; view = [view superview]) {
      id<GSNativeViewPeer> peer = GSNativeViewPeerForView(view);
      if (peer) { [peer focusNativeView:view]; return; }
    }
  gtk_widget_grab_focus(_appKitContent);
}
- (BOOL)miniaturizeNativeWindow
{
  if (!_host) return NO;
  gtk_window_minimize(GTK_WINDOW(_host));
  return YES;
}
- (void)display
{
  [super display];
  GTK4NativeCustomViewInvalidate(_appKitContent,self.bounds);
  [self synchronizeNativeWindow:nil];
}
- (BOOL)focusNativeWindow
{
  if(!gtk_root_get_focus(GTK_ROOT(_host))) gtk_widget_grab_focus(_appKitContent);
  GdkSurface *surface=gtk_native_get_surface(GTK_NATIVE(_host));
  if(surface && gtk_widget_get_mapped(_host)) gdk_toplevel_focus(GDK_TOPLEVEL(surface),GDK_CURRENT_TIME);
  return YES;
}
- (void)displayIfNeeded
{
  [super displayIfNeeded];
  GTK4NativeCustomViewInvalidate(_appKitContent,self.bounds);
  /* Split-view tracking already runs AppKit's autodisplay performer. Commit
   * native geometry at that boundary instead of waiting for the host timer. */
  [self synchronizeNativeWindow:nil];
}
- (void)synchronizeNativeWindow:(id)sender
{
  // GTK callbacks can request AppKit display while a frame or input gesture
  // still uses this widget tree. Let the host timer synchronize after GTK
  // returns, including any structural changes that require replacing peers.
  if (_placing || !_child || !_wantedVisible || g_main_depth()>0) return;
  [self retain];
  _placing = YES;
  @try {
    // AppKit display can be requested by a GTK allocation/draw callback.
    // Reentering GLib there can destroy/rebind widgets in the active GTK frame.
    for (int i = 0; g_main_depth()==0 && i < 64 && g_main_context_pending(NULL); i++)
      g_main_context_iteration(NULL, FALSE);
    if (!_child) return;
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(_host));
    int scale = gdk_surface_get_scale_factor(surface);
    // Toolbar rebuilding also lays out AppKit views. Defer it until GDK and
    // AppKit agree on the scale, before importing any geometry or pane sizes.
    NSNumber *desktopScale = [[[NSUserDefaults standardUserDefaults]
      volatileDomainForName:@"GSThemeDomain"] objectForKey:@"GSScaleFactor"];
    if (desktopScale && fabs(scale - desktopScale.doubleValue) > 0.001) return;
    NSWindow *parentWindow = [window sheetParent] ?: [window parentWindow];
    if (!parentWindow && [NSApp modalWindow] == window && [NSApp mainWindow] != window) parentWindow = [NSApp mainWindow];
    GtkWindow *parent = GTK4NativeHostForWindow(parentWindow);
    if (gtk_window_get_transient_for(GTK_WINDOW(_host)) != parent)
      gtk_window_set_transient_for(GTK_WINDOW(_host), parent);
    BOOL modal = [NSApp modalWindow] == window || [window sheetParent] != nil;
    if (gtk_window_get_modal(GTK_WINDOW(_host)) != modal)
      gtk_window_set_modal(GTK_WINDOW(_host), modal);
    [self updateNativeToolbar];
    NSMutableArray *nativeRects = [NSMutableArray arrayWithArray:[_nativeControls update]];
    [self placeNativeMainMenu];
    BOOL fallbackNeeded=hasMenu || [self titlebarAccessoryArea] || (hasToolbar && ![self canHostToolbar])
      || !GSNativeViewPeerForView(window.contentView);
    gtk_widget_set_visible(_appKitClip,fallbackNeeded);
    for (GTK4NativeTable *peer in [_nativeTables allObjects]) {
      if ([peer update] && !NSIsEmptyRect([peer hostRect]))
        [nativeRects addObject:[NSValue valueWithRect:[peer hostRect]]];
    }
    BOOL minimized = (gdk_toplevel_get_state(GDK_TOPLEVEL(surface)) & GDK_TOPLEVEL_STATE_MINIMIZED) != 0;
    if (!minimized && gtk_widget_get_mapped(_host)) _sawNativeNormal = YES;
    if (_sawNativeNormal && minimized != _wasMinimized) {
      _wasMinimized = minimized;
      NSEvent *event = [NSEvent otherEventWithType:NSAppKitDefined location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:[window windowNumber] context:nil
        subtype:minimized ? GSAppKitWindowMiniaturize : GSAppKitWindowDeminiaturize data1:0 data2:0];
      [NSApp postEvent:event atStart:NO];
    }
    if (!gtk_widget_get_mapped(_host)) { _placing = NO; return; }
    double dx, dy;
    gtk_native_get_surface_transform(GTK_NATIVE(_host), &dx, &dy);
    double alpha = [window alphaValue];
    if (fabs(gtk_widget_get_opacity(_host) - alpha) > 0.001) gtk_widget_set_opacity(_host, alpha);
    int width = gtk_widget_get_width(_host) * scale;
    int height = gtk_widget_get_height(_host) * scale;
    if (width < 1 || height < 1) { _placing = NO; return; }
    Display *display = (Display *)[GSServerForWindow(window) serverDevice];
    Window root = DefaultRootWindow(display), unused;
    NSInteger level = [window level];
    if (level != _nativeLevel) {
      const char *atoms[] = {"_NET_WM_STATE_ABOVE", "_NET_WM_STATE_BELOW"};
      for (int i = 0; i < 2; i++) {
        XEvent request = {0};
        request.xclient.type = ClientMessage;
        request.xclient.window = _parent;
        request.xclient.message_type = XInternAtom(display, "_NET_WM_STATE", False);
        request.xclient.format = 32;
        request.xclient.data.l[0] = i == 0 ? level > NSNormalWindowLevel : level < NSNormalWindowLevel;
        request.xclient.data.l[1] = XInternAtom(display, atoms[i], False);
        request.xclient.data.l[3] = 1;
        XSendEvent(display, root, False, SubstructureRedirectMask | SubstructureNotifyMask, &request);
      }
      _nativeLevel = level;
    }
    NSSize minSize = [window minSize], maxSize = [window maxSize];
    if (!NSEqualSizes(minSize, _nativeMinSize) || !NSEqualSizes(maxSize, _nativeMaxSize)) {
      GtkWidget *content = gtk_window_get_child(GTK_WINDOW(_host));
      gtk_widget_set_size_request(content, MAX(0, ceil(minSize.width / scale)),
        MAX(0, ceil(minSize.height / scale - nativeTitleHeight() - _toolbarExtraHeight)));
      XSizeHints hints;
      long supplied;
      if (XGetWMNormalHints(display, _parent, &hints, &supplied)) {
        hints.flags |= PMaxSize;
        hints.max_width = MIN(65535, MAX(1, maxSize.width));
        hints.max_height = MIN(65535, MAX(1, maxSize.height));
        XSetWMNormalHints(display, _parent, &hints);
      }
      _nativeMinSize = minSize;
      _nativeMaxSize = maxSize;
    }
    int x, y;
    XTranslateCoordinates(display, _parent, root, lround(dx * scale), lround(dy * scale), &x, &y, &unused);
    NSRect geometry = NSMakeRect(x, y, width, height);
    BOOL geometryChanged = !NSEqualRects(geometry, _lastGeometry);
    BOOL sizeChanged = !NSEqualSizes(geometry.size, _lastGeometry.size);
    if (sizeChanged) XMoveResizeWindow(display,_child,x,y,width,height);
    ASSIGNCOPY(_nativeRegions,nativeRects);
    graphene_rect_t body;
    if(gtk_widget_compute_bounds(_nativeContent,_host,&body)) {
      CGFloat factor=window.userSpaceScaleFactor/MAX(1,gtk_widget_get_scale_factor(_host));
      GTK4NativeCustomViewSetScale(_appKitContent,factor);
      GtkAllocation allocation={-lround(body.origin.x),-lround(body.origin.y),
        MAX(1,lround(NSWidth(self.bounds)*factor)),MAX(1,lround(NSHeight(self.bounds)*factor))};
      GTK4NativeClipSetAllocation(_appKitClip,allocation);
      GtkAllocation placement={0,0,MAX(1,gtk_widget_get_width(_nativeContent)),MAX(1,gtk_widget_get_height(_nativeContent))};
      GTK4NativeClipPlace(_appKitClip,_nativeContent,placement);
    }
    if (geometryChanged) {
      // Parent moves do not configure the child: synthesize the ICCCM root-space
      // configure so the normal backend updates frame, backing store and layout.
      XEvent event = {0};
      event.xconfigure.type = ConfigureNotify;
      event.xconfigure.display = display;
      event.xconfigure.event = _child;
      event.xconfigure.window = _child;
      event.xconfigure.x = x;
      event.xconfigure.y = y;
      event.xconfigure.width = width;
      event.xconfigure.height = height;
      XSendEvent(display, _child, False, StructureNotifyMask, &event);
      XFlush(display);
      _lastGeometry = geometry;
    }
    if (gtk_window_is_active(GTK_WINDOW(_host))) {
      Window focus;
      int revert;
      XGetInputFocus(display, &focus, &revert);
      if (focus == _parent) hostActive(G_OBJECT(_host), NULL, self);
    }
  } @finally {
    _placing = NO;
    [self release];
  }
}
- (void)dealloc
{
  GTK4NativeWindowContentDetach(_appKitContent);
  for (GTK4NativeTable *peer in [_nativeTables allObjects]) [peer invalidate];
  [_nativeTables release]; [_nativeRegions release];
  [_nativeControls release];
  [_hostTimer invalidate];
  [_toolbarSignature release];
  [_mainMenuBar release];
  for (GTK4NativeView *bridge in _toolbarSelectionBridges) [bridge invalidate];
  [_toolbarSelectionBridges release];
  if (_host) {
    gtk_window_destroy(GTK_WINDOW(_host));
    g_object_unref(_host);
  }
  [super dealloc];
}
@end
