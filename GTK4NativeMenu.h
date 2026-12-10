#import <AppKit/AppKit.h>
#include <gtk/gtk.h>

/* Synchronous native popup tracking. NO means the current platform/menu is
 * unsupported and the caller must retain the AppKit path. */
BOOL GTK4TrackNativeMenu(NSMenuView *view, NSEvent *event);
BOOL GTK4ShowNativeMenu(NSMenu *menu, NSRect screenRect, NSWindow *owner);

// A native GtkPopoverMenuBar showing an NSMenu. SetMenu only rebuilds the
// GTK model when the menu's items change.
id GTK4NativeMainMenuBarNew(void);
GtkWidget *GTK4NativeMainMenuBarWidget(id bar);
void GTK4NativeMainMenuBarSetMenu(id bar, NSMenu *menu);
