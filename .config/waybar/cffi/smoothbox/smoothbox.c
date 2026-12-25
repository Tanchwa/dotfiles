/*
 * smoothbox — Waybar CFFI module that adopts a sibling module (by default the
 * `#workspaces` widget) and animates its width, so the whole block eases to its
 * new size whenever the content grows or shrinks (new windows, new/removed
 * workspaces, ...).
 *
 * Config (all optional except module_path):
 *   "cffi/smoothbox": {
 *     "module_path": "~/.config/waybar/cffi/smoothbox/libsmoothbox.so",
 *     "target": "workspaces",      // GTK widget name to adopt (CSS #id)
 *     "target-class": "rw",        // optional extra CSS class to match
 *     "duration": 350,             // ms
 *     "name": "smooth-workspaces", // CSS #id of the animated box
 *     "wrap-siblings": false       // true: ignore target/name and instead
 *                                  // wrap EVERY other module in the same
 *                                  // modules-* list in its own animated box
 *   }
 * The module must sit in the same modules-* list as the target module; it
 * takes the target's place visually at its own position.
 *
 * Build: make   (needs gtk3-devel)
 */
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "waybar_cffi_module.h"

const size_t wbcffi_version = 2;

/* ------------------------------------------------------------------------- */
/* SmoothBin: a GtkBin whose requested width tweens toward its child's width */
/* ------------------------------------------------------------------------- */

typedef struct {
  GtkBin parent;
  double cur, from, target;
  gint64 t0;
  guint tick_id;
  gboolean have_size;
  int duration_ms;
} SmoothBin;

typedef struct {
  GtkBinClass parent_class;
} SmoothBinClass;

G_DEFINE_TYPE(SmoothBin, smooth_bin, GTK_TYPE_BIN)
#define SMOOTH_BIN(o) ((SmoothBin*)(o))

/* ease-out-quint, matches cubic-bezier(0.22, 1, 0.36, 1) closely */
static double ease(double t) { return 1.0 - pow(1.0 - t, 5.0); }

static gboolean smooth_bin_tick(GtkWidget* w, GdkFrameClock* fc, gpointer unused) {
  SmoothBin* s = SMOOTH_BIN(w);
  double t = (double)(gdk_frame_clock_get_frame_time(fc) - s->t0) / (s->duration_ms * 1000.0);
  if (t < 0) t = 0;
  if (t >= 1.0) {
    s->cur = s->target;
    s->tick_id = 0;
    gtk_widget_queue_resize(w);
    return G_SOURCE_REMOVE;
  }
  s->cur = s->from + (s->target - s->from) * ease(t);
  gtk_widget_queue_resize(w);
  return G_SOURCE_CONTINUE;
}

static int child_natural_width(GtkWidget* w) {
  GtkWidget* c = gtk_bin_get_child(GTK_BIN(w));
  int min = 0, nat = 0;
  if (c && gtk_widget_get_visible(c)) gtk_widget_get_preferred_width(c, &min, &nat);
  return MAX(min, nat);
}

static void smooth_bin_get_preferred_width(GtkWidget* w, int* min, int* nat) {
  SmoothBin* s = SMOOTH_BIN(w);
  double tgt = child_natural_width(w);

  if (!s->have_size) {
    /* first layout: no animation, just take the size */
    s->cur = s->from = s->target = tgt;
    s->have_size = TRUE;
  } else if (tgt != s->target) {
    /* (re)start an ease from wherever we are now toward the new size */
    s->from = s->cur;
    s->target = tgt;
    s->t0 = g_get_monotonic_time();
    if (s->duration_ms <= 0) {
      s->cur = tgt;
    } else if (!s->tick_id) {
      s->tick_id = gtk_widget_add_tick_callback(w, smooth_bin_tick, NULL, NULL);
    }
  }
  *min = *nat = (int)ceil(s->cur);
}

static void smooth_bin_get_preferred_width_for_height(GtkWidget* w, int h, int* min, int* nat) {
  smooth_bin_get_preferred_width(w, min, nat);
}

static void smooth_bin_get_preferred_height(GtkWidget* w, int* min, int* nat) {
  GtkWidget* c = gtk_bin_get_child(GTK_BIN(w));
  *min = *nat = 0;
  if (c && gtk_widget_get_visible(c)) gtk_widget_get_preferred_height(c, min, nat);
}

static void smooth_bin_get_preferred_height_for_width(GtkWidget* w, int wd, int* min, int* nat) {
  smooth_bin_get_preferred_height(w, min, nat);
}

static GtkSizeRequestMode smooth_bin_get_request_mode(GtkWidget* w) {
  return GTK_SIZE_REQUEST_CONSTANT_SIZE;
}

static void smooth_bin_size_allocate(GtkWidget* w, GtkAllocation* a) {
  gtk_widget_set_allocation(w, a);
  GtkWidget* c = gtk_bin_get_child(GTK_BIN(w));
  if (c && gtk_widget_get_visible(c)) {
    /* growing: child gets its full natural width, anchored left, and the part
     * past our (animated) width is clipped in draw().
     * shrinking: child is stretched to our width so its own CSS background
     * fills the space that is still closing. */
    GtkAllocation ca = *a;
    ca.width = MAX(child_natural_width(w), a->width);
    gtk_widget_size_allocate(c, &ca);
  }
  gtk_widget_set_clip(w, a);
}

static gboolean smooth_bin_draw(GtkWidget* w, cairo_t* cr) {
  int W = gtk_widget_get_allocated_width(w);
  int H = gtk_widget_get_allocated_height(w);
  GtkStyleContext* sc = gtk_widget_get_style_context(w);
  gtk_render_background(sc, cr, 0, 0, W, H);
  gtk_render_frame(sc, cr, 0, 0, W, H);
  cairo_save(cr);
  cairo_rectangle(cr, 0, 0, W, H);
  cairo_clip(cr);
  GTK_WIDGET_CLASS(smooth_bin_parent_class)->draw(w, cr);
  cairo_restore(cr);
  return FALSE;
}

static void smooth_bin_unrealize(GtkWidget* w) {
  SmoothBin* s = SMOOTH_BIN(w);
  if (s->tick_id) {
    gtk_widget_remove_tick_callback(w, s->tick_id);
    s->tick_id = 0;
    s->cur = s->target;
  }
  GTK_WIDGET_CLASS(smooth_bin_parent_class)->unrealize(w);
}

static void smooth_bin_class_init(SmoothBinClass* klass) {
  GtkWidgetClass* wc = GTK_WIDGET_CLASS(klass);
  wc->get_preferred_width = smooth_bin_get_preferred_width;
  wc->get_preferred_width_for_height = smooth_bin_get_preferred_width_for_height;
  wc->get_preferred_height = smooth_bin_get_preferred_height;
  wc->get_preferred_height_for_width = smooth_bin_get_preferred_height_for_width;
  wc->get_request_mode = smooth_bin_get_request_mode;
  wc->size_allocate = smooth_bin_size_allocate;
  wc->draw = smooth_bin_draw;
  wc->unrealize = smooth_bin_unrealize;
  gtk_widget_class_set_css_name(wc, "smoothbox");
}

static void smooth_bin_init(SmoothBin* s) {
  gtk_widget_set_has_window(GTK_WIDGET(s), FALSE);
  s->duration_ms = 350;
}

/* ------------------------------------------------------------------------- */
/* CFFI module                                                               */
/* ------------------------------------------------------------------------- */

typedef struct {
  GtkWidget* root;    /* waybar's event box for this module (weak) */
  GtkWidget* bin;     /* our SmoothBin (weak) */
  GtkWidget* adopted; /* the sibling we moved inside bin (weak) */
  char* target;
  char* target_class;
  gboolean wrap_siblings;
  int duration;
  guint source_id;
  int tries;
} Module;

/* ABI v2 passes every value as JSON text; unwrap simple strings/numbers */
static char* json_scalar(const char* v) {
  while (*v == ' ' || *v == '\n' || *v == '\t') v++;
  char* s = g_strdup(v);
  g_strstrip(s);
  size_t n = strlen(s);
  if (n >= 2 && s[0] == '"' && s[n - 1] == '"') {
    memmove(s, s + 1, n - 2);
    s[n - 2] = '\0';
  }
  return s;
}

typedef struct {
  const char* name;
  const char* cls;
  gboolean found;
} FindCtx;

static void find_cb(GtkWidget* w, gpointer data) {
  FindCtx* f = data;
  if (f->found) return;
  if (g_strcmp0(gtk_widget_get_name(w), f->name) == 0 &&
      (!f->cls || !*f->cls || gtk_style_context_has_class(gtk_widget_get_style_context(w), f->cls))) {
    f->found = TRUE;
    return;
  }
  if (GTK_IS_CONTAINER(w)) gtk_container_forall(GTK_CONTAINER(w), find_cb, f);
}

/* wrap-siblings mode: put every other module in our box into its own SmoothBin,
 * in place (same position and packing). The bins then live and die with the
 * bar's box exactly like the modules did. */
static gboolean wrap_siblings(Module* m) {
  GtkWidget* parent = m->root ? gtk_widget_get_parent(m->root) : NULL;
  if (!parent || !GTK_IS_BOX(parent)) return FALSE;

  GList* kids = gtk_container_get_children(GTK_CONTAINER(parent));
  if (g_list_length(kids) < 2) {
    g_list_free(kids);
    return FALSE;
  }
  for (GList* l = kids; l; l = l->next) {
    GtkWidget* sib = GTK_WIDGET(l->data);
    if (sib == m->root || G_TYPE_CHECK_INSTANCE_TYPE(sib, smooth_bin_get_type())) continue;

    gboolean expand, fill;
    guint padding;
    GtkPackType pack;
    int pos = 0;
    gtk_box_query_child_packing(GTK_BOX(parent), sib, &expand, &fill, &padding, &pack);
    gtk_container_child_get(GTK_CONTAINER(parent), sib, "position", &pos, NULL);

    GtkWidget* bin = g_object_new(smooth_bin_get_type(), NULL);
    SMOOTH_BIN(bin)->duration_ms = m->duration;
    g_object_ref(sib);
    gtk_container_remove(GTK_CONTAINER(parent), sib);
    gtk_container_add(GTK_CONTAINER(bin), sib);
    g_object_unref(sib);
    if (pack == GTK_PACK_START)
      gtk_box_pack_start(GTK_BOX(parent), bin, expand, fill, padding);
    else
      gtk_box_pack_end(GTK_BOX(parent), bin, expand, fill, padding);
    gtk_box_reorder_child(GTK_BOX(parent), bin, pos);
    gtk_widget_show(bin);
  }
  g_list_free(kids);
  return TRUE;
}

static gboolean try_adopt(gpointer data) {
  Module* m = data;
  if (m->wrap_siblings) {
    if (wrap_siblings(m) || ++m->tries >= 100) goto stop;
    return G_SOURCE_CONTINUE;
  }
  if (!m->root || !m->bin) goto stop;

  GtkWidget* parent = gtk_widget_get_parent(m->root);
  GtkWidget* sib = NULL;
  if (parent && GTK_IS_CONTAINER(parent)) {
    GList* kids = gtk_container_get_children(GTK_CONTAINER(parent));
    for (GList* l = kids; l && !sib; l = l->next) {
      if (l->data == m->root) continue;
      FindCtx f = {m->target, m->target_class, FALSE};
      find_cb(GTK_WIDGET(l->data), &f);
      if (f.found) sib = GTK_WIDGET(l->data);
    }
    g_list_free(kids);
  }

  if (!sib) {
    if (++m->tries < 100) return G_SOURCE_CONTINUE; /* retry for ~10s */
    g_warning("smoothbox: no sibling widget named '%s' found", m->target);
    goto stop;
  }

  g_object_ref(sib);
  gtk_container_remove(GTK_CONTAINER(parent), sib);
  gtk_container_add(GTK_CONTAINER(m->bin), sib);
  g_object_unref(sib);
  m->adopted = sib;
  g_object_add_weak_pointer(G_OBJECT(sib), (gpointer*)&m->adopted);

stop:
  m->source_id = 0;
  return G_SOURCE_REMOVE;
}

void* wbcffi_init(const wbcffi_init_info* info, const wbcffi_config_entry* cfg, size_t n) {
  Module* m = g_new0(Module, 1);
  int duration = 350;
  char* name = g_strdup("smooth-workspaces");
  m->target = g_strdup("workspaces");

  for (size_t i = 0; i < n; i++) {
    char* v = json_scalar(cfg[i].value);
    if (!strcmp(cfg[i].key, "target")) {
      g_free(m->target);
      m->target = v;
      v = NULL;
    } else if (!strcmp(cfg[i].key, "target-class")) {
      m->target_class = v;
      v = NULL;
    } else if (!strcmp(cfg[i].key, "duration")) {
      duration = atoi(v);
    } else if (!strcmp(cfg[i].key, "wrap-siblings")) {
      m->wrap_siblings = !strcmp(v, "true");
    } else if (!strcmp(cfg[i].key, "name")) {
      g_free(name);
      name = v;
      v = NULL;
    }
    g_free(v);
  }
  m->duration = duration;

  m->root = GTK_WIDGET(info->get_root_widget(info->obj));
  g_object_add_weak_pointer(G_OBJECT(m->root), (gpointer*)&m->root);

  if (m->wrap_siblings) {
    g_free(name);
  } else {
    m->bin = g_object_new(smooth_bin_get_type(), NULL);
    SMOOTH_BIN(m->bin)->duration_ms = duration;
    gtk_widget_set_name(m->bin, name);
    g_free(name);
    gtk_container_add(GTK_CONTAINER(m->root), m->bin);
    gtk_widget_show(m->bin);
    g_object_add_weak_pointer(G_OBJECT(m->bin), (gpointer*)&m->bin);
  }

  /* siblings are packed into the bar after all modules are constructed */
  m->source_id = g_timeout_add(100, try_adopt, m);
  return m;
}

void wbcffi_deinit(void* instance) {
  Module* m = instance;
  if (m->source_id) g_source_remove(m->source_id);
  /* hand the adopted widget back so its owner (the real module) controls its
   * lifetime, not our container */
  if (m->adopted && m->bin && gtk_widget_get_parent(m->adopted) == m->bin) {
    g_object_ref(m->adopted);
    gtk_container_remove(GTK_CONTAINER(m->bin), m->adopted);
    g_object_unref(m->adopted);
  }
  if (m->adopted) g_object_remove_weak_pointer(G_OBJECT(m->adopted), (gpointer*)&m->adopted);
  if (m->bin) g_object_remove_weak_pointer(G_OBJECT(m->bin), (gpointer*)&m->bin);
  if (m->root) g_object_remove_weak_pointer(G_OBJECT(m->root), (gpointer*)&m->root);
  g_free(m->target);
  g_free(m->target_class);
  g_free(m);
}

/* Waybar calls these unconditionally, so provide no-op versions */
void wbcffi_update(void* instance) {}
void wbcffi_refresh(void* instance, int signal) {}
void wbcffi_doaction(void* instance, const char* action_name) {}
