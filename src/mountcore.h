/* CensusMount core — original code, Detroit Automation Academy.
   SHA-256/HMAC, AWS Signature Version 4 signing, URL handling,
   bookmark serialization, SFTP batch construction. No third-party
   code; C11 standard library only. */
#ifndef MOUNTCORE_H
#define MOUNTCORE_H
#include <stddef.h>
#include <stdint.h>

#define CM_VERSION "0.1.0"
#define CM_NAME "CensusMount"

/* SHA-256 (FIPS 180-4), implemented in-house. */
typedef struct {
    uint32_t h[8];
    uint64_t len;
    unsigned char buf[64];
    size_t buflen;
} cm_sha256;
void cm_sha256_init(cm_sha256 *s);
void cm_sha256_update(cm_sha256 *s, const void *data, size_t len);
void cm_sha256_final(cm_sha256 *s, unsigned char out[32]);
void cm_sha256_once(const void *data, size_t len, unsigned char out[32]);
void cm_hmac_sha256(const unsigned char *key, size_t keylen,
                    const void *data, size_t len, unsigned char out[32]);
void cm_hex(const unsigned char *in, size_t len, char *out); /* out: 2*len+1 */

/* Percent-encode per RFC 3986 unreserved set; keep_slash for S3 keys.
   Returns malloc'd string or NULL. */
char *cm_url_encode(const char *in, int keep_slash);
char *cm_url_decode(const char *in);

/* Parsed URL. All fields malloc'd (may be empty strings, never NULL
   on success). port 0 = scheme default. */
typedef struct {
    char *scheme, *user, *host, *path, *query;
    int port;
} cm_url;
int cm_url_parse(const char *text, cm_url *out); /* 0 ok */
void cm_url_free(cm_url *u);

/* AWS SigV4: build Authorization header value for a request.
   service "s3", region e.g. "us-east-1". amzdate "YYYYMMDDTHHMMSSZ",
   datestamp "YYYYMMDD". canonical_uri already encoded, canonical_query
   may be "". payload_hash_hex is hex SHA-256 of body (or of empty).
   extra_headers: "name:value\n" lines already lowercased+sorted, or "".
   signed_headers: e.g. "host;x-amz-content-sha256;x-amz-date".
   Returns malloc'd header value or NULL. */
char *cm_sigv4_authorization(const char *method, const char *canonical_uri,
    const char *canonical_query, const char *canonical_headers,
    const char *signed_headers, const char *payload_hash_hex,
    const char *access_key, const char *secret_key,
    const char *region, const char *service,
    const char *amzdate, const char *datestamp);

/* Bookmark. protocol: "webdav" | "smb" | "sftp" | "s3".
   For s3: host = endpoint host, path = "/bucket/prefix",
   user = access key id; secret lives in the Keychain, never here.
   region used by s3 only. local_path: mirror folder (sftp/s3) or
   preferred mount point (webdav/smb, may be empty). */
typedef struct {
    char *name, *protocol, *host, *path, *user, *region, *local_path;
    int port;
} cm_bookmark;
void cm_bookmark_free(cm_bookmark *b);
/* One line, tab-separated, backslash-escaped. malloc'd. */
char *cm_bookmark_serialize(const cm_bookmark *b);
int cm_bookmark_parse(const char *line, cm_bookmark *out); /* 0 ok */
/* 1 if protocol mounts as a true Finder volume via NetFS. */
int cm_protocol_is_mount(const char *protocol);
/* Human label, honest about mechanism. Static string. */
const char *cm_protocol_label(const char *protocol);
/* Validate: returns NULL if ok, else static reason string. */
const char *cm_bookmark_validate(const cm_bookmark *b);

/* SFTP batch script for mirror sync. direction: 0 download, 1 upload.
   Returns malloc'd script for `sftp -b -`. Paths are quoted for sftp. */
char *cm_sftp_batch(const cm_bookmark *b, int upload);

/* Sanitize a bookmark name into a safe folder/volume name. malloc'd. */
char *cm_safe_name(const char *name);

#endif
