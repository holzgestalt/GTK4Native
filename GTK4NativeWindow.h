#import <GNUstepGUI/GSWindowDecorationView.h>
#include <gtk/gtk.h>

BOOL GTK4NativeWindowsAvailable(void);
GtkWindow *GTK4NativeHostForWindow(NSWindow *window);
GtkWidget *GTK4NativeWidgetForView(NSView *view);
void GTK4NativeRoundWindowCorners(GtkWidget *widget, gpointer unused);
double GTK4NativeWindowCornerRadius(GtkWidget *widget);

@class GTK4NativeControls;

@interface GTK4NativeWindowDecorationView : GSWindowDecorationView
{
@public
  GtkWidget *_host;
  GtkWidget *_header;
  GtkWidget *_nativeContent;
  GtkWidget *_nativeBackground;
  GtkWidget *_nativeContentOverlay;
  id _mainMenuBar;
  GtkWidget *_appKitContent;
  GtkWidget *_appKitClip;
  NSHashTable *_nativeTables;
  GTK4NativeControls *_nativeControls;
  NSArray *_nativeRegions;
  GtkWidget *_nativeToolbar;
  GtkWidget *_nativeToolbarItems;
  GtkWidget *_nativeToolbarSearch;
  GtkWidget *_nativeToolbarSearchRows;
  CGFloat _toolbarSearchHeight;
  GtkWidget *_nativeToolbarSelections;
  GtkWidget *_toolbarOverflow;
  NSArray *_toolbarSignature;
  NSMutableArray *_toolbarSelectionBridges;
  CGFloat _toolbarExtraHeight;
  BOOL _updatingToolbar;
  gint64 _toolbarValidationTime;
  NSTimer *_hostTimer;
  unsigned long _child;
  unsigned long _parent;
  NSRect _lastGeometry;
  BOOL _placing;
  BOOL _wantedVisible;
  BOOL _wasMinimized;
  BOOL _sawNativeNormal;
  NSInteger _nativeLevel;
  NSSize _nativeMinSize;
  NSSize _nativeMaxSize;
}
- (void)synchronizeNativeWindow:(id)sender;
/** Shows menu as a native GTK menu bar over the strip AppKit reserves for
 * its in-window menu, or removes it when menu is nil. */
- (void)setNativeMainMenu:(NSMenu *)menu;
@end
