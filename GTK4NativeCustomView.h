#import <AppKit/AppKit.h>
#include <gtk/gtk.h>
/* Custom AppKit drawing lives inside a GTK scene node. No child X window. */
BOOL GTK4NativeCanWrapView(NSView *view);
GtkWidget *GTK4NativeCustomViewNew(NSView *view, CGFloat scale);
BOOL GTK4NativeIsCustomView(GtkWidget *widget);
/* A view a scene can't show natively, and its subviews, drawn by AppKit. Its
 * input goes through AppKit's event queue, which hit-tests its subviews. */
GtkWidget *GTK4NativeIslandViewNew(NSView *view, CGFloat scale);
/* Refresh cached measurements and, after geometry readback, dirty layout. */
void GTK4NativeUpdateIsland(GtkWidget *widget, BOOL placed);
void GTK4NativeCustomViewInvalidate(GtkWidget *widget, NSRect rect);
void GTK4NativeCustomViewSetScale(GtkWidget *widget,CGFloat scale);
/* Window fallback content is composed and hit-tested by GTK, never by an
 * overlapping backend X window. The host owns the source decoration view. */
GtkWidget *GTK4NativeWindowContentNew(NSView *view, CGFloat scale);
void GTK4NativeWindowContentDetach(GtkWidget *widget);
