// Linux checkout probe: loads a live Stripe Checkout URL in WebKitGTK and reports which requests fail and why.
// Test tool only. Flags in argv[2] (comma list): cookies, itp, ephemeral, nodnt.
#include <gtk/gtk.h>
#include <webkit2/webkit2.h>
#include <string.h>

static void on_failed(WebKitWebResource *r, GError *e, gpointer d) {
    (void) d;
    g_print("REQUEST FAILED %s: %s (%s %d)\n", webkit_web_resource_get_uri(r), e->message, g_quark_to_string(e->domain), e->code);
}
static void on_started(WebKitWebView *v, WebKitWebResource *r, WebKitURIRequest *q, gpointer d) {
    (void) v; (void) q; (void) d;
    g_signal_connect(r, "failed", G_CALLBACK(on_failed), NULL);
}
static gboolean on_load_failed_tls(WebKitWebView *v, const char *uri, GTlsCertificate *c, GTlsCertificateFlags f, gpointer d) {
    (void) v; (void) c; (void) d;
    g_print("TLS FAILED %s flags=%d\n", uri, f);
    return FALSE;
}
static gboolean on_load_failed(WebKitWebView *v, WebKitLoadEvent ev, const char *uri, GError *e, gpointer d) {
    (void) v; (void) d;
    g_print("LOAD FAILED %s event=%d: %s\n", uri, ev, e->message);
    return FALSE;
}
static gboolean probe(gpointer view) {
    const char *script =
        "const t=(n,u,o)=>fetch(u,o).then(r=>console.log('PROBE '+n+' '+r.status)).catch(e=>console.log('PROBE '+n+' ERR '+e));"
        "t('github-cors','https://api.github.com/zen');"
        "t('stripe-api-get','https://api.stripe.com/v1/',{mode:'no-cors'});"
        "t('stripe-js','https://js.stripe.com/v3/');"
        "t('stripe-merchant-ui','https://merchant-ui-api.stripe.com/elements/wallet-config');"
        "t('own-site','https://thelongviewapp.com/api/billing/prices');"
        "t('same-origin',location.href);";
    webkit_web_view_evaluate_javascript(WEBKIT_WEB_VIEW(view), script, -1, NULL, NULL, NULL, NULL, NULL);
    return G_SOURCE_REMOVE;
}
static gboolean done(gpointer d) { (void) d; gtk_main_quit(); return G_SOURCE_REMOVE; }

int main(int argc, char **argv) {
    const char *url = argc > 1 ? argv[1] : "https://example.com/";
    const char *flags = argc > 2 ? argv[2] : "";
    gtk_init(&argc, &argv);
    g_print("WebKitGTK %u.%u.%u flags=[%s]\n", webkit_get_major_version(), webkit_get_minor_version(), webkit_get_micro_version(), flags);
    GtkWidget *window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_window_set_default_size(GTK_WINDOW(window), 520, 760);
    WebKitWebContext *ctx = strstr(flags, "ephemeral") ? webkit_web_context_new_ephemeral() : webkit_web_context_get_default();
    if (strstr(flags, "cookies"))
        webkit_cookie_manager_set_accept_policy(webkit_web_context_get_cookie_manager(ctx), WEBKIT_COOKIE_POLICY_ACCEPT_ALWAYS);
    if (strstr(flags, "itp"))
        webkit_website_data_manager_set_itp_enabled(webkit_web_context_get_website_data_manager(ctx), FALSE);
    GtkWidget *view = webkit_web_view_new_with_context(ctx);
    WebKitSettings *s = webkit_web_view_get_settings(WEBKIT_WEB_VIEW(view));
    webkit_settings_set_enable_write_console_messages_to_stdout(s, TRUE);
    g_signal_connect(view, "resource-load-started", G_CALLBACK(on_started), NULL);
    g_signal_connect(view, "load-failed-with-tls-errors", G_CALLBACK(on_load_failed_tls), NULL);
    g_signal_connect(view, "load-failed", G_CALLBACK(on_load_failed), NULL);
    gtk_container_add(GTK_CONTAINER(window), view);
    webkit_web_view_load_uri(WEBKIT_WEB_VIEW(view), url);
    gtk_widget_show_all(window);
    g_timeout_add_seconds(12, probe, view);
    g_timeout_add_seconds(30, done, NULL);
    gtk_main();
    return 0;
}
