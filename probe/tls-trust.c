// A GIO module that WebKitGTK's network process loads (GIO_EXTRA_MODULES), so that Stripe's checkout can load.
//
// Why: api.stripe.com sends a five certificate chain that is cross-signed through DigiCert's old "High
// Assurance EV Root CA". OpenSSL and browsers accept it. GnuTLS, which glib-networking (and so WebKitGTK)
// uses, answers "issuer unknown" once a distribution's trust store no longer carries that old root
// (Ubuntu's 2026-11-30 update dropped it), and every request to api.stripe.com fails, so Stripe's page
// shows "Something went wrong".
//
// What: wraps the default trust database. A chain the default database rejects ONLY for an unknown
// issuer is checked once more against that one public root (TLV_EXTRA_ROOT, a PEM file, fingerprint
// 7431e5f4c3c1ce4690774f0b61e05440883ba9a01ed00ba6abd7806ed3b118cf), and ONLY when the host is Stripe's.
// Every other host, every other error and every successful check are left exactly as they were.

#include <gio/gio.h>
#include <string.h>

typedef struct { GTlsDatabase parent; GTlsDatabase *base; GTlsDatabase *extra; } TlvDb;
typedef struct { GTlsDatabaseClass parent; } TlvDbClass;
static GType tlv_db_get_type(void);
G_DEFINE_TYPE(TlvDb, tlv_db, G_TYPE_TLS_DATABASE)

static gboolean is_stripe_host(GSocketConnectable *identity) {
    if (!identity) return FALSE;
    char *name = NULL;
    if (G_IS_NETWORK_ADDRESS(identity)) name = g_strdup(g_network_address_get_hostname(G_NETWORK_ADDRESS(identity)));
    else name = g_socket_connectable_to_string(identity);
    if (!name) return FALSE;
    char *colon = strchr(name, ':');
    if (colon) *colon = 0;
    gboolean ok = g_str_equal(name, "stripe.com") || g_str_has_suffix(name, ".stripe.com") ||
                  g_str_equal(name, "stripecdn.com") || g_str_has_suffix(name, ".stripecdn.com");
    g_free(name);
    return ok;
}

static GTlsCertificateFlags verify_chain(GTlsDatabase *self, GTlsCertificate *chain, const gchar *purpose, GSocketConnectable *identity,
                                         GTlsInteraction *interaction, GTlsDatabaseVerifyFlags flags, GCancellable *cancellable, GError **error) {
    TlvDb *db = (TlvDb *) self;
    GTlsCertificateFlags result = g_tls_database_verify_chain(db->base, chain, purpose, identity, interaction, flags, cancellable, error);
    if (result == G_TLS_CERTIFICATE_UNKNOWN_CA && db->extra && is_stripe_host(identity)) {
        // The chain's trust is checked against the extra root only; the host name was already matched above.
        GTlsCertificateFlags again = g_tls_database_verify_chain(db->extra, chain, purpose, NULL, interaction, flags, cancellable, NULL);
        if (again == 0) result = 0;
    }
    return result;
}
static gchar *create_handle(GTlsDatabase *s, GTlsCertificate *c) { return g_tls_database_create_certificate_handle(((TlvDb *) s)->base, c); }
static GTlsCertificate *lookup_handle(GTlsDatabase *s, const gchar *h, GTlsInteraction *i, GTlsDatabaseLookupFlags f, GCancellable *c, GError **e) {
    return g_tls_database_lookup_certificate_for_handle(((TlvDb *) s)->base, h, i, f, c, e);
}
static GTlsCertificate *lookup_issuer(GTlsDatabase *s, GTlsCertificate *c, GTlsInteraction *i, GTlsDatabaseLookupFlags f, GCancellable *ca, GError **e) {
    return g_tls_database_lookup_certificate_issuer(((TlvDb *) s)->base, c, i, f, ca, e);
}
static GList *lookup_issued_by(GTlsDatabase *s, GByteArray *dn, GTlsInteraction *i, GTlsDatabaseLookupFlags f, GCancellable *c, GError **e) {
    return g_tls_database_lookup_certificates_issued_by(((TlvDb *) s)->base, dn, i, f, c, e);
}
static void tlv_db_class_init(TlvDbClass *k) {
    GTlsDatabaseClass *d = G_TLS_DATABASE_CLASS(k);
    d->verify_chain = verify_chain;
    d->create_certificate_handle = create_handle;
    d->lookup_certificate_for_handle = lookup_handle;
    d->lookup_certificate_issuer = lookup_issuer;
    d->lookup_certificates_issued_by = lookup_issued_by;
}
static void tlv_db_init(TlvDb *self) { (void) self; }

static gboolean install(gpointer data) {
    (void) data;
    const char *path = g_getenv("TLV_EXTRA_ROOT");
    GTlsBackend *backend = g_tls_backend_get_default();
    if (!path || !backend) return G_SOURCE_REMOVE;
    GTlsDatabase *base = g_tls_backend_get_default_database(backend);
    GTlsDatabase *extra = g_tls_file_database_new(path, NULL);
    if (!base || !extra) { g_printerr("tls-trust: not installed (base %p extra %p)\n", (void *) base, (void *) extra); return G_SOURCE_REMOVE; }
    TlvDb *db = g_object_new(tlv_db_get_type(), NULL);
    db->base = base;
    db->extra = extra;
    g_tls_backend_set_default_database(backend, G_TLS_DATABASE(db));
    g_printerr("tls-trust: installed for Stripe hosts\n");
    return G_SOURCE_REMOVE;
}

void g_io_module_load(GIOModule *module) {
    g_type_module_use(G_TYPE_MODULE(module));  // the type is static: stay loaded
    // Scanning modules holds a lock that asking for the TLS backend would take again, so wait for the main loop.
    g_idle_add(install, NULL);
}
void g_io_module_unload(GIOModule *module) { (void) module; }
char **g_io_module_query(void) { return g_new0(char *, 1); }
