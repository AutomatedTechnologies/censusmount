/* CensusMount core tests — portable, no network. */
#include "../src/mountcore.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int pass = 0, fail = 0;
#define CHECK(name, cond) do { \
    if (cond) { pass++; printf("PASS %s\n", name); } \
    else { fail++; printf("FAIL %s\n", name); } } while (0)

static void hex_of(const char *s, char out[65]) {
    unsigned char d[32];
    cm_sha256_once(s, strlen(s), d);
    cm_hex(d, 32, out);
}

int main(void) {
    char h[65];
    hex_of("", h);
    CHECK("sha256-empty", !strcmp(h,
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"));
    hex_of("abc", h);
    CHECK("sha256-abc", !strcmp(h,
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"));
    /* multi-block + streaming */
    cm_sha256 s; cm_sha256_init(&s);
    for (int i = 0; i < 1000; i++) cm_sha256_update(&s, "a", 1);
    unsigned char d[32]; cm_sha256_final(&s, d); cm_hex(d, 32, h);
    CHECK("sha256-1000a-stream", !strcmp(h,
        "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3"));
    /* HMAC RFC 4231 case 1 */
    unsigned char key[20]; memset(key, 0x0b, 20);
    cm_hmac_sha256(key, 20, "Hi There", 8, d); cm_hex(d, 32, h);
    CHECK("hmac-rfc4231-1", !strcmp(h,
        "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"));

    /* SigV4: AWS documentation example (GET iam ListUsers) */
    char *auth = cm_sigv4_authorization("GET", "/", "Action=ListUsers&Version=2010-05-08",
        "content-type:application/x-www-form-urlencoded; charset=utf-8\n"
        "host:iam.amazonaws.com\n"
        "x-amz-date:20150830T123600Z\n",
        "content-type;host;x-amz-date",
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "AKIDEXAMPLE", "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY",
        "us-east-1", "iam", "20150830T123600Z", "20150830");
    CHECK("sigv4-aws-example", auth && strstr(auth,
        "Signature=5d672d79c15b13162d9279b0855cfba6789a8edb4c82c400e06b5924a6f2b5d7"));
    free(auth);

    char *enc = cm_url_encode("a b/c+d~e", 0);
    CHECK("url-encode", enc && !strcmp(enc, "a%20b%2Fc%2Bd~e")); free(enc);
    enc = cm_url_encode("a b/c", 1);
    CHECK("url-encode-keep-slash", enc && !strcmp(enc, "a%20b/c")); free(enc);
    char *dec = cm_url_decode("a%20b%2Fc");
    CHECK("url-decode", dec && !strcmp(dec, "a b/c")); free(dec);

    cm_url u;
    CHECK("url-parse", cm_url_parse(
        "https://justin@files.example.com:8443/dav/root?x=1", &u) == 0 &&
        !strcmp(u.scheme,"https") && !strcmp(u.user,"justin") &&
        !strcmp(u.host,"files.example.com") && u.port == 8443 &&
        !strcmp(u.path,"/dav/root") && !strcmp(u.query,"x=1"));
    cm_url_free(&u);
    CHECK("url-parse-bad", cm_url_parse("not a url", &u) != 0);

    cm_bookmark b = {0};
    b.name = "Home NAS\tTab"; b.protocol = "webdav";
    b.host = "nas.local"; b.path = "/dav"; b.user = "justin";
    b.region = ""; b.local_path = "/Users/justin/Volumes/Home"; b.port = 5006;
    char *line = cm_bookmark_serialize(&b);
    cm_bookmark b2;
    CHECK("bookmark-roundtrip", line &&
          cm_bookmark_parse(line, &b2) == 0 &&
          !strcmp(b2.name, "Home NAS\tTab") &&
          !strcmp(b2.protocol, "webdav") && b2.port == 5006 &&
          !strcmp(b2.local_path, "/Users/justin/Volumes/Home"));
    free(line); cm_bookmark_free(&b2);

    CHECK("protocol-mount-webdav", cm_protocol_is_mount("webdav") == 1);
    CHECK("protocol-mount-smb", cm_protocol_is_mount("smb") == 1);
    CHECK("protocol-mirror-sftp", cm_protocol_is_mount("sftp") == 0);
    CHECK("protocol-mirror-s3", cm_protocol_is_mount("s3") == 0);
    CHECK("label-honest-sftp",
          strstr(cm_protocol_label("sftp"), "not a mount") != NULL);
    CHECK("label-honest-s3",
          strstr(cm_protocol_label("s3"), "not a mount") != NULL);

    cm_bookmark bad = {0};
    bad.name="x"; bad.protocol="s3"; bad.host="s3.amazonaws.com";
    bad.path="bucket"; bad.user="AK"; bad.region="us-east-1";
    bad.local_path=""; bad.port=0;
    CHECK("validate-s3-path", cm_bookmark_validate(&bad) != NULL);
    bad.path = "/bucket/prefix";
    CHECK("validate-s3-ok", cm_bookmark_validate(&bad) == NULL);
    bad.protocol = "ftp";
    CHECK("validate-protocol", cm_bookmark_validate(&bad) != NULL);

    cm_bookmark sf = {0};
    sf.name="srv"; sf.protocol="sftp"; sf.host="srv.example.com";
    sf.path="/home/justin/docs"; sf.user="justin"; sf.region="";
    sf.local_path="/Users/justin/Mirrors/srv"; sf.port=22;
    char *batch = cm_sftp_batch(&sf, 0);
    CHECK("sftp-batch-download", batch &&
          strstr(batch, "get -r \"/home/justin/docs\" .") != NULL);
    free(batch);
    batch = cm_sftp_batch(&sf, 1);
    CHECK("sftp-batch-upload", batch &&
          strstr(batch, "put -r . \"/home/justin/docs\"") != NULL);
    free(batch);

    char *safe = cm_safe_name("a/b:c");
    CHECK("safe-name", safe && !strcmp(safe, "a-b-c")); free(safe);
    safe = cm_safe_name("...hidden");
    CHECK("safe-name-dots", safe && !strcmp(safe, "hidden")); free(safe);

    printf("mountcore: %d pass, %d fail\n", pass, fail);
    return fail ? 1 : 0;
}
