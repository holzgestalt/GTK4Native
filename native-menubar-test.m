#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSTheme.h>
#import "GTK4NativeMenu.h"
#import "GTK4NativeWindow.h"
#include <gtk/gtk.h>
#include <math.h>

// The window's in-window menu is a native GtkPopoverMenuBar laid over the
// strip AppKit reserves for its own menu view.

@interface MenuBarTarget : NSObject
@property (nonatomic, assign) int activations;
- (void)choose:(id)sender;
@end
@implementation MenuBarTarget
- (void)choose:(id)sender { self.activations++; }
@end

static void pumpEvents(void)
{
  while (g_main_context_iteration(NULL, FALSE)) {}
  [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                          beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

static NSMenuView *hostedMenuView(NSView *decoration)
{
  for (NSView *view in decoration.subviews)
    if ([view isKindOfClass:[NSMenuView class]]) return (NSMenuView *)view;
  return nil;
}

int main(void)
{
  @autoreleasepool {
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{@"GSTheme":@"GTK4Native"}];
    [NSApplication sharedApplication];
    NSCAssert([NSStringFromClass([[GSTheme theme] class]) isEqualToString:@"GTK4NativeTheme"],
      @"test must exercise the GTK4Native theme");

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100,100,420,260)
      styleMask:NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask
      backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    MenuBarTarget *target = [MenuBarTarget new];
    NSMenu *menubar = [[NSMenu alloc] initWithTitle:@"Menubar"];
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    [[file addItemWithTitle:@"Choose" action:@selector(choose:) keyEquivalent:@""] setTarget:target];
    [[menubar addItemWithTitle:@"File" action:NULL keyEquivalent:@""] setSubmenu:file];
    [file release];
    [window setMenu:menubar];
    [window makeKeyAndOrderFront:nil];

    GTK4NativeWindowDecorationView *decoration = (id)[[window contentView] superview];
    NSCAssert([decoration isKindOfClass:[GTK4NativeWindowDecorationView class]], @"GTK hosts the window");
    GtkWidget *host = decoration->_host;
    for (int i = 0; i < 200 && (!gtk_widget_get_mapped(host) || gtk_widget_get_width(host) < 1); i++) pumpEvents();
    for (int i = 0; i < 20; i++) pumpEvents();
    NSCAssert(gtk_widget_get_mapped(host), @"GTK host is mapped");

    NSMenuView *menuView = hostedMenuView(decoration);
    NSCAssert(menuView && [menuView isHidden], @"AppKit keeps its menu strip but does not draw it");
    NSCAssert(decoration->_mainMenuBar, @"the window has a native menu bar");
    GtkWidget *bar = GTK4NativeMainMenuBarWidget(decoration->_mainMenuBar);
    NSCAssert(GTK_IS_POPOVER_MENU_BAR(bar) && gtk_widget_get_mapped(bar), @"GTK shows the menu bar");

    // Same AppKit-to-GTK mapping the native controls use.
    graphene_rect_t body, strip;
    NSCAssert(gtk_widget_compute_bounds(decoration->_nativeContent, host, &body)
              && gtk_widget_compute_bounds(bar, host, &strip), @"GTK allocated the menu bar");
    CGFloat factor = [window userSpaceScaleFactor] / MAX(1, gtk_widget_get_scale_factor(host));
    NSRect frame = [menuView frame];
    CGFloat appKitTop = (NSMaxY([decoration bounds]) - NSMaxY(frame)) * factor;
    NSCAssert(fabs(strip.origin.y - appKitTop) <= 1 && fabs(strip.size.height - NSHeight(frame) * factor) <= 1
              && fabs(strip.size.width - body.size.width) <= 1,
              @"the GTK menu bar covers AppKit's menu strip (GTK %.1f+%.1f, AppKit %.1f+%.1f)",
              strip.origin.y, strip.size.height, appKitTop, NSHeight(frame) * factor);

    NSCAssert(gtk_widget_activate_action(bar, "native.item0", NULL), @"GTK dispatched the menu bar action");
    for (int i = 0; i < 100 && target.activations == 0; i++) pumpEvents();
    NSCAssert(target.activations == 1, @"menu bar selection reached the AppKit target");

    // Plain top-level items, like AppKit's Hide and Quit, join the first menu.
    [[menubar addItemWithTitle:@"Quit" action:@selector(choose:) keyEquivalent:@"q"] setTarget:target];
    [[GSTheme theme] updateAllWindowsWithMenu:menubar];
    for (int i = 0; i < 20; i++) pumpEvents();
    GMenuModel *model = gtk_popover_menu_bar_get_menu_model(GTK_POPOVER_MENU_BAR(bar));
    GMenuModel *first = g_menu_model_get_item_link(model, 0, G_MENU_LINK_SUBMENU);
    NSCAssert(g_menu_model_get_n_items(model) == 1 && first && g_menu_model_get_n_items(first) == 2,
              @"Quit is a section at the end of the first menu");
    g_object_unref(first);
    NSCAssert(gtk_widget_activate_action(bar, "native.item1", NULL), @"GTK dispatched Quit");
    for (int i = 0; i < 100 && target.activations == 1; i++) pumpEvents();
    NSCAssert(target.activations == 2, @"Quit reached the AppKit target");

    [window setMenu:nil];
    for (int i = 0; i < 5; i++) pumpEvents();
    NSCAssert(decoration->_mainMenuBar == nil, @"removing the menu removes the native bar");

    [window close];
    [window release];
    [menubar release];
    [target release];
    NSLog(@"GTK4Native menu bar test passed");
  }
  return 0;
}
