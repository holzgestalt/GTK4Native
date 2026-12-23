#import "GTK4NativeImages.h"
#import <Foundation/NSData.h>
#import <AppKit/NSBitmapImageRep.h>
#import <AppKit/NSGraphics.h>
#import <AppKit/NSGraphicsContext.h>
#include <gtk/gtk.h>

static const struct { NSString *name; const char *icon; } symbols[] = {
  {@"NSAddTemplate", "list-add-symbolic"},
  {@"NSRemoveTemplate", "list-remove-symbolic"},
  {@"NSFollowLinkFreestandingTemplate", "go-jump-symbolic"},
  {@"NSRefreshTemplate", "view-refresh-symbolic"},
  {@"NSRefreshFreestandingTemplate", "view-refresh-symbolic"},
  {@"NSStopProgressTemplate", "process-stop-symbolic"},
  {@"NSStopProgressFreestandingTemplate", "process-stop-symbolic"},
  {@"NSEnterFullScreenTemplate", "view-fullscreen-symbolic"},
  {@"NSExitFullScreenTemplate", "view-restore-symbolic"},
  {@"NSGoLeftTemplate", "go-previous-symbolic"},
  {@"NSGoRightTemplate", "go-next-symbolic"},
  {@"NSLeftFacingTriangleTemplate", "pan-start-symbolic"},
  {@"NSRightFacingTriangleTemplate", "pan-end-symbolic"},
  {@"NSIconViewTemplate", "view-grid-symbolic"},
  {@"NSListViewTemplate", "view-list-symbolic"},
  {@"NSLockLockedTemplate", "changes-prevent-symbolic"},
  {@"NSLockUnlockedTemplate", "changes-allow-symbolic"},
  {@"NSBluetoothTemplate", "bluetooth-symbolic"},
  {@"NSTouchBarPlayTemplate", "media-playback-start-symbolic"},
  {@"NSTouchBarRecordStopTemplate", "media-playback-stop-symbolic"},
  {@"NSTouchBarPauseTemplate", "media-playback-pause-symbolic"},
  {@"NSTouchBarDeleteTemplate", "user-trash-symbolic"},
  {@"NSTouchBarSearchTemplate", "system-search-symbolic"},
  {@"NSTouchBarSidebarTemplate", "sidebar-show-symbolic"},
};

// System symbols (+[NSImage imageWithSystemSymbolName:...]) with a GTK
// counterpart, in order of preference: icon themes name these differently.
static const struct { NSString *name; const char *icons[3]; } systemSymbols[] = {
  {@"line.3.horizontal.decrease.circle", {"funnel-outline-symbolic", "funnel-symbolic", "view-filter-symbolic"}},
  {@"line.3.horizontal.decrease.circle.fill", {"funnel-symbolic", "view-filter-symbolic", NULL}},
  {@"exclamationmark.octagon", {"dialog-error-symbolic", NULL, NULL}},
  {@"exclamationmark.octagon.fill", {"dialog-error-symbolic", NULL, NULL}},
  {@"doc.text", {"text-x-generic-symbolic", "x-office-document-symbolic", NULL}},
  {@"magnifyingglass", {"system-search-symbolic", NULL, NULL}},
  {@"plus", {"list-add-symbolic", NULL, NULL}},
  {@"minus", {"list-remove-symbolic", NULL, NULL}},
  {@"xmark", {"window-close-symbolic", NULL, NULL}},
  {@"play.fill", {"media-playback-start-symbolic", NULL, NULL}},
  {@"stop.fill", {"media-playback-stop-symbolic", NULL, NULL}},
  {@"sidebar.left", {"sidebar-show-symbolic", NULL, NULL}},
  {@"sidebar.leading", {"sidebar-show-symbolic", NULL, NULL}},
  {@"sidebar.right", {"sidebar-show-right-symbolic", NULL, NULL}},
  {@"sidebar.trailing", {"sidebar-show-right-symbolic", NULL, NULL}},
};

NSString *GTK4NativeSystemSymbolNameForImage(NSImage *image)
{
  // GNUstep keeps a system symbol's name in its private GSImageSymbolRep.
  for(NSImageRep *rep in image.representations)
    if([rep respondsToSelector:@selector(symbolName)]) return [rep performSelector:@selector(symbolName)];
  return nil;
}

const char *GTK4NativeSymbolicIconForImage(NSImage *image)
{
  if(!image.isTemplate || !gdk_display_get_default()) return NULL;
  GtkIconTheme *theme=gtk_icon_theme_get_for_display(gdk_display_get_default());
  for(NSUInteger i=0;i<sizeof(symbols)/sizeof(symbols[0]);i++)
    if([image.name isEqual:symbols[i].name] && gtk_icon_theme_has_icon(theme,symbols[i].icon)) return symbols[i].icon;
  NSString *symbol=GTK4NativeSystemSymbolNameForImage(image);
  if(symbol)
    for(NSUInteger i=0;i<sizeof(systemSymbols)/sizeof(systemSymbols[0]);i++)
      if([symbol isEqual:systemSymbols[i].name])
        for(NSUInteger j=0;j<3 && systemSymbols[i].icons[j];j++)
          if(gtk_icon_theme_has_icon(theme,systemSymbols[i].icons[j])) return systemSymbols[i].icons[j];
  return NULL;
}

// A template image as a symbolic paintable: its shape is a mask that GTK
// fills with the widget's foreground colour when it draws it, so the image
// follows the style (light, dark, hover, insensitive) as an icon does.
typedef struct { GObject parent; GdkTexture *mask; int width, height; } GTK4NativeTemplatePaintable;
typedef struct { GObjectClass parent; } GTK4NativeTemplatePaintableClass;
static void templatePaintableInit(GdkPaintableInterface *iface);
static void templateSymbolicInit(GtkSymbolicPaintableInterface *iface);
G_DEFINE_TYPE_WITH_CODE(GTK4NativeTemplatePaintable, gtk4native_template_paintable, G_TYPE_OBJECT,
  G_IMPLEMENT_INTERFACE(GDK_TYPE_PAINTABLE, templatePaintableInit)
  G_IMPLEMENT_INTERFACE(GTK_TYPE_SYMBOLIC_PAINTABLE, templateSymbolicInit))

static void templateFinalize(GObject *object)
{
  g_clear_object(&((GTK4NativeTemplatePaintable *)object)->mask);
  G_OBJECT_CLASS(gtk4native_template_paintable_parent_class)->finalize(object);
}
static void gtk4native_template_paintable_class_init(GTK4NativeTemplatePaintableClass *cls)
{ G_OBJECT_CLASS(cls)->finalize=templateFinalize; }
static void gtk4native_template_paintable_init(GTK4NativeTemplatePaintable *paintable) {}

static void templateSnapshotSymbolic(GtkSymbolicPaintable *symbolic, GdkSnapshot *snapshot,
  double width, double height, const GdkRGBA *colors, gsize count)
{
  GTK4NativeTemplatePaintable *paintable=(GTK4NativeTemplatePaintable *)symbolic;
  graphene_rect_t rect=GRAPHENE_RECT_INIT(0,0,width,height);
  GdkRGBA black={0,0,0,1};
  gtk_snapshot_push_mask(GTK_SNAPSHOT(snapshot),GSK_MASK_MODE_ALPHA);
  gtk_snapshot_append_texture(GTK_SNAPSHOT(snapshot),paintable->mask,&rect);
  gtk_snapshot_pop(GTK_SNAPSHOT(snapshot));
  gtk_snapshot_append_color(GTK_SNAPSHOT(snapshot),count>0?&colors[0]:&black,&rect);
  gtk_snapshot_pop(GTK_SNAPSHOT(snapshot));
}
static void templateSnapshot(GdkPaintable *paintable, GdkSnapshot *snapshot, double width, double height)
{
  templateSnapshotSymbolic(GTK_SYMBOLIC_PAINTABLE(paintable),snapshot,width,height,NULL,0);
}
static int templateWidth(GdkPaintable *paintable) { return ((GTK4NativeTemplatePaintable *)paintable)->width; }
static int templateHeight(GdkPaintable *paintable) { return ((GTK4NativeTemplatePaintable *)paintable)->height; }
static GdkPaintableFlags templateFlags(GdkPaintable *paintable)
{ return GDK_PAINTABLE_STATIC_SIZE|GDK_PAINTABLE_STATIC_CONTENTS; }
static void templatePaintableInit(GdkPaintableInterface *iface)
{
  iface->snapshot=templateSnapshot;
  iface->get_intrinsic_width=templateWidth;
  iface->get_intrinsic_height=templateHeight;
  iface->get_flags=templateFlags;
}
static void templateSymbolicInit(GtkSymbolicPaintableInterface *iface)
{ iface->snapshot_symbolic=templateSnapshotSymbolic; }

GdkPaintable *GTK4NativeTemplatePaintableForImage(NSImage *image, CGFloat scale)
{
  if(!image.isTemplate) return NULL;
  NSSize size=image.size;
  int width=MAX(1,lround(size.width*scale)),height=MAX(1,lround(size.height*scale));
  // Drawn at three pixels a unit, so it stays sharp on a scaled display.
  int pixelsWide=width*3,pixelsHigh=height*3;
  NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
    pixelsWide:pixelsWide pixelsHigh:pixelsHigh bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
    isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:32];
  memset(bitmap.bitmapData,0,bitmap.bytesPerRow*bitmap.pixelsHigh);
  NSGraphicsContext *previous=[NSGraphicsContext currentContext];
  [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap]];
  [NSGraphicsContext saveGraphicsState];
  @try {
    [image drawInRect:NSMakeRect(0,0,pixelsWide,pixelsHigh) fromRect:NSZeroRect
      operation:NSCompositeSourceOver fraction:1.0];
  } @finally {
    [NSGraphicsContext restoreGraphicsState];
    [[NSGraphicsContext currentContext] flushGraphics];
    [NSGraphicsContext setCurrentContext:previous];
  }
  GBytes *bytes=g_bytes_new(bitmap.bitmapData,bitmap.bytesPerRow*bitmap.pixelsHigh);
  GdkTexture *mask=gdk_memory_texture_new(pixelsWide,pixelsHigh,GDK_MEMORY_R8G8B8A8_PREMULTIPLIED,
    bytes,bitmap.bytesPerRow);
  g_bytes_unref(bytes);
  [bitmap release];
  GTK4NativeTemplatePaintable *paintable=g_object_new(gtk4native_template_paintable_get_type(),NULL);
  paintable->mask=mask; paintable->width=width; paintable->height=height;
  return GDK_PAINTABLE(paintable);
}

void GTK4NativeInstallTemplateImages(void)
{
  if(!gdk_display_get_default()) return;
  GtkIconTheme *theme=gtk_icon_theme_get_for_display(gdk_display_get_default());
  for(NSUInteger i=0;i<sizeof(symbols)/sizeof(symbols[0]);i++) {
    if([NSImage imageNamed:symbols[i].name] || !gtk_icon_theme_has_icon(theme,symbols[i].icon)) continue;
    GtkIconPaintable *icon=gtk_icon_theme_lookup_icon(theme,symbols[i].icon,NULL,16,1,
      GTK_TEXT_DIR_NONE,GTK_ICON_LOOKUP_FORCE_SYMBOLIC);
    GFile *file=gtk_icon_paintable_get_file(icon);
    GFileInputStream *stream=file?g_file_read(file,NULL,NULL):NULL;
    GdkPixbuf *pixels=stream?gdk_pixbuf_new_from_stream_at_scale(G_INPUT_STREAM(stream),16,16,TRUE,NULL,NULL):NULL;
    // This raster is only an AppKit resource/printing fallback. Hosted controls
    // keep live GtkImages, never snapshots of GTK controls.
    if(pixels) {
      gchar *png=NULL; gsize length=0;
      if(gdk_pixbuf_save_to_buffer(pixels,&png,&length,"png",NULL,NULL)) {
        NSImage *image=[[NSImage alloc] initWithData:[NSData dataWithBytes:png length:length]];
        [image setTemplate:YES]; [image setName:symbols[i].name];
        [image release]; g_free(png);
      }
      g_object_unref(pixels);
    }
    if(stream) g_object_unref(stream);
    g_object_unref(icon);
  }
}
