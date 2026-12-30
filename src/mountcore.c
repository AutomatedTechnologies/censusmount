/* CensusMount core — original code, Detroit Automation Academy. */
#include "mountcore.h"
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

/* ---------- SHA-256 ---------- */
static const uint32_t K256[64] = {
 0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
 0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
 0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
 0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
 0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
 0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
 0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
 0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
#define ROR(x,n) (((x)>>(n))|((x)<<(32-(n))))
static void sha_block(cm_sha256 *s, const unsigned char *p) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++)
        w[i] = ((uint32_t)p[i*4]<<24)|((uint32_t)p[i*4+1]<<16)|
               ((uint32_t)p[i*4+2]<<8)|(uint32_t)p[i*4+3];
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ROR(w[i-15],7)^ROR(w[i-15],18)^(w[i-15]>>3);
        uint32_t s1 = ROR(w[i-2],17)^ROR(w[i-2],19)^(w[i-2]>>10);
        w[i] = w[i-16]+s0+w[i-7]+s1;
    }
    uint32_t a=s->h[0],b=s->h[1],c=s->h[2],d=s->h[3],
             e=s->h[4],f=s->h[5],g=s->h[6],h=s->h[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1=ROR(e,6)^ROR(e,11)^ROR(e,25);
        uint32_t ch=(e&f)^(~e&g);
        uint32_t t1=h+S1+ch+K256[i]+w[i];
        uint32_t S0=ROR(a,2)^ROR(a,13)^ROR(a,22);
        uint32_t mj=(a&b)^(a&c)^(b&c);
        uint32_t t2=S0+mj;
        h=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2;
    }
    s->h[0]+=a;s->h[1]+=b;s->h[2]+=c;s->h[3]+=d;
    s->h[4]+=e;s->h[5]+=f;s->h[6]+=g;s->h[7]+=h;
}
void cm_sha256_init(cm_sha256 *s) {
    static const uint32_t h0[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,
        0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    memcpy(s->h, h0, sizeof h0); s->len = 0; s->buflen = 0;
}
void cm_sha256_update(cm_sha256 *s, const void *data, size_t len) {
    const unsigned char *p = data;
    s->len += len;
    while (len) {
        size_t take = 64 - s->buflen;
        if (take > len) take = len;
        memcpy(s->buf + s->buflen, p, take);
        s->buflen += take; p += take; len -= take;
        if (s->buflen == 64) { sha_block(s, s->buf); s->buflen = 0; }
    }
}
void cm_sha256_final(cm_sha256 *s, unsigned char out[32]) {
    uint64_t bits = s->len * 8;
    unsigned char pad = 0x80;
    cm_sha256_update(s, &pad, 1);
    unsigned char zero = 0;
    while (s->buflen != 56) cm_sha256_update(s, &zero, 1);
    unsigned char lb[8];
    for (int i = 0; i < 8; i++) lb[i] = (unsigned char)(bits >> (56 - 8*i));
    /* update() would change len; feed length block directly */
    memcpy(s->buf + 56, lb, 8);
    sha_block(s, s->buf);
    for (int i = 0; i < 8; i++) {
        out[i*4]   = (unsigned char)(s->h[i] >> 24);
        out[i*4+1] = (unsigned char)(s->h[i] >> 16);
        out[i*4+2] = (unsigned char)(s->h[i] >> 8);
        out[i*4+3] = (unsigned char)(s->h[i]);
    }
}
void cm_sha256_once(const void *data, size_t len, unsigned char out[32]) {
    cm_sha256 s; cm_sha256_init(&s);
    cm_sha256_update(&s, data, len); cm_sha256_final(&s, out);
}
void cm_hmac_sha256(const unsigned char *key, size_t keylen,
                    const void *data, size_t len, unsigned char out[32]) {
    unsigned char k[64], kh[32];
    memset(k, 0, sizeof k);
    if (keylen > 64) { cm_sha256_once(key, keylen, kh); memcpy(k, kh, 32); }
    else memcpy(k, key, keylen);
    unsigned char pad[64];
    cm_sha256 s;
    for (int i = 0; i < 64; i++) pad[i] = k[i] ^ 0x36;
    cm_sha256_init(&s); cm_sha256_update(&s, pad, 64);
    cm_sha256_update(&s, data, len);
    unsigned char inner[32]; cm_sha256_final(&s, inner);
    for (int i = 0; i < 64; i++) pad[i] = k[i] ^ 0x5c;
    cm_sha256_init(&s); cm_sha256_update(&s, pad, 64);
    cm_sha256_update(&s, inner, 32); cm_sha256_final(&s, out);
}
void cm_hex(const unsigned char *in, size_t len, char *out) {
    static const char *d = "0123456789abcdef";
    for (size_t i = 0; i < len; i++) {
        out[i*2] = d[in[i] >> 4]; out[i*2+1] = d[in[i] & 15];
    }
    out[len*2] = 0;
}

/* ---------- small helpers ---------- */
static char *xstrndup(const char *s, size_t n) {
    char *r = malloc(n + 1);
    if (!r) return NULL;
    memcpy(r, s, n); r[n] = 0; return r;
}
static char *xstrdup(const char *s) { return xstrndup(s ? s : "", strlen(s ? s : "")); }
char *cm_url_encode(const char *in, int keep_slash) {
    static const char *d = "0123456789ABCDEF";
    size_t cap = strlen(in) * 3 + 1;
    char *out = malloc(cap);
    if (!out) return NULL;
    size_t o = 0;
    for (const unsigned char *p = (const unsigned char *)in; *p; p++) {
        unsigned char c = *p;
        int unres = isalnum(c) || c=='-' || c=='_' || c=='.' || c=='~' ||
                    (keep_slash && c=='/');
        if (unres) out[o++] = (char)c;
        else { out[o++]='%'; out[o++]=d[c>>4]; out[o++]=d[c&15]; }
    }
    out[o] = 0; return out;
}
char *cm_url_decode(const char *in) {
    char *out = malloc(strlen(in) + 1);
    if (!out) return NULL;
    size_t o = 0;
    for (size_t i = 0; in[i]; i++) {
        if (in[i] == '%' && isxdigit((unsigned char)in[i+1]) &&
            isxdigit((unsigned char)in[i+2])) {
            char h[3] = {in[i+1], in[i+2], 0};
            out[o++] = (char)strtol(h, NULL, 16); i += 2;
        } else out[o++] = in[i];
    }
    out[o] = 0; return out;
}

int cm_url_parse(const char *text, cm_url *out) {
    memset(out, 0, sizeof *out);
    const char *sep = strstr(text, "://");
    if (!sep || sep == text) return -1;
    out->scheme = xstrndup(text, (size_t)(sep - text));
    const char *rest = sep + 3;
    const char *slash = strchr(rest, '/');
    const char *auth_end = slash ? slash : rest + strlen(rest);
    const char *at = NULL;
    for (const char *p = rest; p < auth_end; p++) if (*p == '@') at = p;
    const char *hostport = rest;
    if (at) {
        out->user = xstrndup(rest, (size_t)(at - rest));
        hostport = at + 1;
    } else out->user = xstrdup("");
    const char *colon = NULL;
    for (const char *p = hostport; p < auth_end; p++) if (*p == ':') colon = p;
    if (colon) {
        out->host = xstrndup(hostport, (size_t)(colon - hostport));
        out->port = atoi(colon + 1);
    } else {
        out->host = xstrndup(hostport, (size_t)(auth_end - hostport));
        out->port = 0;
    }
    const char *q = slash ? strchr(slash, '?') : NULL;
    if (slash && q) {
        out->path = xstrndup(slash, (size_t)(q - slash));
        out->query = xstrdup(q + 1);
    } else if (slash) {
        out->path = xstrdup(slash); out->query = xstrdup("");
    } else {
        out->path = xstrdup("/"); out->query = xstrdup("");
    }
    if (!out->scheme || !out->user || !out->host || !out->path || !out->query)
        return -1;
    return 0;
}
void cm_url_free(cm_url *u) {
    free(u->scheme); free(u->user); free(u->host);
    free(u->path); free(u->query);
    memset(u, 0, sizeof *u);
}

/* ---------- SigV4 ---------- */
char *cm_sigv4_authorization(const char *method, const char *canonical_uri,
    const char *canonical_query, const char *canonical_headers,
    const char *signed_headers, const char *payload_hash_hex,
    const char *access_key, const char *secret_key,
    const char *region, const char *service,
    const char *amzdate, const char *datestamp) {
    size_t cap = strlen(method) + strlen(canonical_uri) +
        strlen(canonical_query) + strlen(canonical_headers) +
        strlen(signed_headers) + strlen(payload_hash_hex) + 64;
    char *creq = malloc(cap);
    if (!creq) return NULL;
    snprintf(creq, cap, "%s\n%s\n%s\n%s\n%s\n%s", method, canonical_uri,
             canonical_query, canonical_headers, signed_headers,
             payload_hash_hex);
    unsigned char digest[32]; char digest_hex[65];
    cm_sha256_once(creq, strlen(creq), digest);
    cm_hex(digest, 32, digest_hex);
    free(creq);
    char scope[128];
    snprintf(scope, sizeof scope, "%s/%s/%s/aws4_request",
             datestamp, region, service);
    char sts[512];
    snprintf(sts, sizeof sts, "AWS4-HMAC-SHA256\n%s\n%s\n%s",
             amzdate, scope, digest_hex);
    /* signing key chain */
    char ksecret[512];
    snprintf(ksecret, sizeof ksecret, "AWS4%s", secret_key);
    unsigned char k1[32], k2[32], k3[32], k4[32], sig[32];
    cm_hmac_sha256((unsigned char *)ksecret, strlen(ksecret),
                   datestamp, strlen(datestamp), k1);
    cm_hmac_sha256(k1, 32, region, strlen(region), k2);
    cm_hmac_sha256(k2, 32, service, strlen(service), k3);
    cm_hmac_sha256(k3, 32, "aws4_request", 12, k4);
    cm_hmac_sha256(k4, 32, sts, strlen(sts), sig);
    char sig_hex[65]; cm_hex(sig, 32, sig_hex);
    size_t ocap = strlen(access_key) + strlen(scope) +
                  strlen(signed_headers) + 160;
    char *out = malloc(ocap);
    if (!out) return NULL;
    snprintf(out, ocap,
        "AWS4-HMAC-SHA256 Credential=%s/%s, SignedHeaders=%s, Signature=%s",
        access_key, scope, signed_headers, sig_hex);
    return out;
}

/* ---------- bookmarks ---------- */
void cm_bookmark_free(cm_bookmark *b) {
    free(b->name); free(b->protocol); free(b->host); free(b->path);
    free(b->user); free(b->region); free(b->local_path);
    memset(b, 0, sizeof *b);
}
static size_t esc_len(const char *s) {
    size_t n = 0;
    for (; *s; s++) n += (*s=='\\' || *s=='\t' || *s=='\n') ? 2 : 1;
    return n;
}
static char *esc_write(char *dst, const char *s) {
    for (; *s; s++) {
        if (*s=='\\') { *dst++='\\'; *dst++='\\'; }
        else if (*s=='\t') { *dst++='\\'; *dst++='t'; }
        else if (*s=='\n') { *dst++='\\'; *dst++='n'; }
        else *dst++ = *s;
    }
    return dst;
}
char *cm_bookmark_serialize(const cm_bookmark *b) {
    const char *f[7] = {b->name, b->protocol, b->host, b->path,
                        b->user, b->region, b->local_path};
    size_t cap = 32;
    for (int i = 0; i < 7; i++) cap += esc_len(f[i] ? f[i] : "") + 1;
    char *out = malloc(cap);
    if (!out) return NULL;
    char *w = out;
    for (int i = 0; i < 7; i++) {
        w = esc_write(w, f[i] ? f[i] : "");
        *w++ = '\t';
    }
    w += snprintf(w, cap - (size_t)(w - out), "%d", b->port);
    *w = 0;
    return out;
}
int cm_bookmark_parse(const char *line, cm_bookmark *out) {
    memset(out, 0, sizeof *out);
    char **f[7] = {&out->name, &out->protocol, &out->host, &out->path,
                   &out->user, &out->region, &out->local_path};
    const char *p = line;
    for (int i = 0; i < 7; i++) {
        size_t cap = 64, len = 0;
        char *buf = malloc(cap);
        if (!buf) return -1;
        while (*p && *p != '\t' && *p != '\n') {
            char c = *p++;
            if (c == '\\' && *p) {
                char e = *p++;
                c = (e=='t') ? '\t' : (e=='n') ? '\n' : e;
            }
            if (len + 2 > cap) { cap *= 2; buf = realloc(buf, cap); }
            buf[len++] = c;
        }
        buf[len] = 0;
        *f[i] = buf;
        if (*p == '\t') p++;
        else if (i < 6) { /* missing fields */ }
    }
    out->port = atoi(p);
    return 0;
}
int cm_protocol_is_mount(const char *protocol) {
    return protocol && (!strcmp(protocol, "webdav") ||
                        !strcmp(protocol, "smb"));
}
const char *cm_protocol_label(const char *protocol) {
    if (!protocol) return "Unknown";
    if (!strcmp(protocol, "webdav")) return "WebDAV — Finder volume mount";
    if (!strcmp(protocol, "smb"))    return "SMB — Finder volume mount";
    if (!strcmp(protocol, "sftp"))   return "SFTP — local mirror folder (sync, not a mount)";
    if (!strcmp(protocol, "s3"))     return "S3-compatible — local mirror folder (sync, not a mount)";
    return "Unknown";
}
const char *cm_bookmark_validate(const cm_bookmark *b) {
    if (!b->name || !b->name[0]) return "name is empty";
    if (!b->protocol ||
        (strcmp(b->protocol,"webdav") && strcmp(b->protocol,"smb") &&
         strcmp(b->protocol,"sftp") && strcmp(b->protocol,"s3")))
        return "protocol must be webdav, smb, sftp, or s3";
    if (!b->host || !b->host[0]) return "host is empty";
    if (strchr(b->host, ' ') || strchr(b->host, '/'))
        return "host must be a hostname, not a URL";
    if (!strcmp(b->protocol, "s3")) {
        if (!b->path || b->path[0] != '/' || !b->path[1])
            return "s3 path must be /bucket[/prefix]";
        if (!b->user || !b->user[0]) return "s3 access key id is empty";
        if (!b->region || !b->region[0]) return "s3 region is empty";
    }
    if (b->port < 0 || b->port > 65535) return "port out of range";
    return NULL;
}
static char *sftp_quote(const char *path) {
    /* sftp batch: double-quote, escape " and \ */
    size_t cap = strlen(path) * 2 + 3;
    char *out = malloc(cap);
    if (!out) return NULL;
    char *w = out; *w++ = '"';
    for (const char *p = path; *p; p++) {
        if (*p == '"' || *p == '\\') *w++ = '\\';
        *w++ = *p;
    }
    *w++ = '"'; *w = 0;
    return out;
}
char *cm_sftp_batch(const cm_bookmark *b, int upload) {
    const char *remote = (b->path && b->path[0]) ? b->path : ".";
    const char *local = (b->local_path && b->local_path[0]) ? b->local_path : ".";
    char *rq = sftp_quote(remote), *lq = sftp_quote(local);
    if (!rq || !lq) { free(rq); free(lq); return NULL; }
    size_t cap = strlen(rq) + strlen(lq) + 128;
    char *out = malloc(cap);
    if (out) {
        if (upload)
            snprintf(out, cap, "lcd %s\nput -r . %s\nbye\n", lq, rq);
        else
            snprintf(out, cap, "lcd %s\nget -r %s .\nbye\n", lq, rq);
    }
    free(rq); free(lq);
    return out;
}
char *cm_safe_name(const char *name) {
    char *out = xstrdup(name ? name : "volume");
    for (char *p = out; *p; p++)
        if (*p=='/' || *p==':' || (unsigned char)*p < 32) *p = '-';
    /* trim leading dots/spaces */
    char *s = out;
    while (*s==' ' || *s=='.') s++;
    if (!*s) { free(out); return xstrdup("volume"); }
    if (s != out) memmove(out, s, strlen(s) + 1);
    return out;
}
