#import <gtk/gtk.h>

/* A layout manager for translated AppKit constraints.
 *
 * The theme describes a container's layout with GtkConstraint and
 * GtkConstraintGuide objects, but GtkConstraintLayout's solver corrupts its
 * objective when a soft constraint is removed (GTK 4.18 and earlier), so
 * layouts end up with stale positions and minimum sizes that only grow.
 * This manager keeps the same objects as a description and solves each
 * layout from scratch with libs-gui's Cassowary solver, using AppKit's
 * ordered priority levels.
 *
 * When libs-gui's solver is not available, or GTK4_NATIVE_GTK_CONSTRAINT_LAYOUT
 * is set, GTK4NativeAutoLayoutNew() returns a GtkConstraintLayout and the
 * functions below forward to it.
 */
GtkLayoutManager *GTK4NativeAutoLayoutNew(void);
/* Whether GTK4NativeAutoLayoutNew() returns this manager, not GtkConstraintLayout. */
gboolean GTK4NativeAutoLayoutIsNative(void);
/* Both take ownership of the object, like gtk_constraint_layout_add_*(). */
void GTK4NativeAutoLayoutAddConstraint(GtkLayoutManager *manager, GtkConstraint *constraint);
void GTK4NativeAutoLayoutAddGuide(GtkLayoutManager *manager, GtkConstraintGuide *guide);
