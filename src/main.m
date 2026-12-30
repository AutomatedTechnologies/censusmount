/* CensusMount — mount remote storage in Finder, or mirror it locally.
   Detroit Automation Academy. Original code; no third-party components,
   no licence key, no activation.
   WebDAV and SMB mount as true Finder volumes through Apple's NetFS.
   SFTP and S3-compatible storage sync to a local mirror folder —
   labelled as a mirror, never claimed as a mount (macOS has no
   built-in SFTP/S3 filesystem, and kernel/FUSE extensions are not
   bundled). System tools used, not bundled: /usr/bin/sftp, /usr/bin/curl.
   Passwords and S3 secrets live in the macOS Keychain. */
#import <Cocoa/Cocoa.h>
#import <NetFS/NetFS.h>
#import <Security/Security.h>
#include "mountcore.h"
#include <string.h>
#include <time.h>

static NSString *const kVersion = @"0.1.0";
static NSString *const kAppName = @"CensusMount";

/* ---------- storage ---------- */
static NSString *SupportDir(void) {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:
        @"Library/Application Support/CensusMount"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
        withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}
static NSString *BookmarksPath(void) {
    return [SupportDir() stringByAppendingPathComponent:@"bookmarks.tsv"];
}
static NSMutableArray *LoadBookmarks(void) {
    NSMutableArray *out = [NSMutableArray array];
    NSString *text = [NSString stringWithContentsOfFile:BookmarksPath()
        encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (![line length]) continue;
        cm_bookmark b;
        if (cm_bookmark_parse([line UTF8String], &b) != 0) continue;
        [out addObject:@{
            @"name": @(b.name ?: ""), @"protocol": @(b.protocol ?: ""),
            @"host": @(b.host ?: ""), @"path": @(b.path ?: ""),
            @"user": @(b.user ?: ""), @"region": @(b.region ?: ""),
            @"local": @(b.local_path ?: ""), @"port": @(b.port)}];
        cm_bookmark_free(&b);
    }
    return out;
}
static void SaveBookmarks(NSArray *bookmarks) {
    NSMutableString *text = [NSMutableString string];
    for (NSDictionary *d in bookmarks) {
        cm_bookmark b = {0};
        b.name = (char *)[d[@"name"] UTF8String];
        b.protocol = (char *)[d[@"protocol"] UTF8String];
        b.host = (char *)[d[@"host"] UTF8String];
        b.path = (char *)[d[@"path"] UTF8String];
        b.user = (char *)[d[@"user"] UTF8String];
        b.region = (char *)[d[@"region"] UTF8String];
        b.local_path = (char *)[d[@"local"] UTF8String];
        b.port = [d[@"port"] intValue];
        char *line = cm_bookmark_serialize(&b);
        if (line) { [text appendFormat:@"%s\n", line]; free(line); }
    }
    [text writeToFile:BookmarksPath() atomically:YES
             encoding:NSUTF8StringEncoding error:NULL];
}

/* ---------- Keychain ---------- */
static NSString *KeychainGet(NSString *account) {
    NSDictionary *q = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kAppName,
        (__bridge id)kSecAttrAccount: account,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne};
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &result) != errSecSuccess)
        return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}
static void KeychainSet(NSString *account, NSString *secret) {
    NSDictionary *q = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kAppName,
        (__bridge id)kSecAttrAccount: account};
    SecItemDelete((__bridge CFDictionaryRef)q);
    if (![secret length]) return;
    NSMutableDictionary *add = [q mutableCopy];
    add[(__bridge id)kSecValueData] =
        [secret dataUsingEncoding:NSUTF8StringEncoding];
    SecItemAdd((__bridge CFDictionaryRef)add, NULL);
}

/* ---------- helpers ---------- */
static NSString *MirrorDir(NSDictionary *b) {
    if ([b[@"local"] length]) return b[@"local"];
    char *safe = cm_safe_name([b[@"name"] UTF8String]);
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"CensusMount Mirrors/%s", safe]];
    free(safe);
    return dir;
}
static NSString *RunTask(NSString *launch, NSArray *args, NSString *stdinText,
                         int *exitCode) {
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = launch;
    task.arguments = args;
    NSPipe *outPipe = [NSPipe pipe];
    task.standardOutput = outPipe;
    task.standardError = outPipe;
    if (stdinText) {
        NSPipe *inPipe = [NSPipe pipe];
        task.standardInput = inPipe;
        [task launch];
        [[inPipe fileHandleForWriting]
            writeData:[stdinText dataUsingEncoding:NSUTF8StringEncoding]];
        [[inPipe fileHandleForWriting] closeFile];
    } else {
        [task launch];
    }
    NSData *data = [[outPipe fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    if (exitCode) *exitCode = task.terminationStatus;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        ?: @"";
}

/* S3 signed curl request. Returns body; HTTP status via out param. */
static NSString *S3Request(NSDictionary *b, NSString *secret,
                           NSString *method, NSString *key,
                           NSString *query, NSString *uploadFile,
                           int *httpStatus) {
    NSString *host = b[@"host"];
    NSString *bucketPath = b[@"path"]; /* /bucket[/prefix] */
    NSString *fullKey = key;
    NSString *uriPath;
    if ([fullKey length]) {
        char *enc = cm_url_encode([fullKey UTF8String], 1);
        uriPath = [NSString stringWithFormat:@"%@/%s", bucketPath, enc];
        free(enc);
    } else uriPath = bucketPath;
    time_t now = time(NULL);
    struct tm tmv; gmtime_r(&now, &tmv);
    char amzdate[32], datestamp[16];
    strftime(amzdate, sizeof amzdate, "%Y%m%dT%H%M%SZ", &tmv);
    strftime(datestamp, sizeof datestamp, "%Y%m%d", &tmv);
    unsigned char emptyHash[32]; char emptyHex[65];
    cm_sha256_once("", 0, emptyHash); cm_hex(emptyHash, 32, emptyHex);
    NSString *payloadHash = @(emptyHex);
    if (uploadFile) {
        NSData *data = [NSData dataWithContentsOfFile:uploadFile];
        unsigned char digest[32]; char hex[65];
        cm_sha256_once(data.bytes, data.length, digest);
        cm_hex(digest, 32, hex);
        payloadHash = @(hex);
    }
    NSString *headers = [NSString stringWithFormat:
        @"host:%@\nx-amz-content-sha256:%@\nx-amz-date:%s\n",
        host, payloadHash, amzdate];
    char *auth = cm_sigv4_authorization(
        [method UTF8String], [uriPath UTF8String],
        query ? [query UTF8String] : "",
        [headers UTF8String], "host;x-amz-content-sha256;x-amz-date",
        [payloadHash UTF8String], [b[@"user"] UTF8String],
        [secret UTF8String], [b[@"region"] UTF8String], "s3",
        amzdate, datestamp);
    if (!auth) { if (httpStatus) *httpStatus = 0; return @""; }
    NSString *url = [NSString stringWithFormat:@"https://%@%@%@",
        host, uriPath, query ? [@"?" stringByAppendingString:query] : @""];
    NSMutableArray *args = [NSMutableArray arrayWithObjects:
        @"-sS", @"-X", method,
        @"-H", [NSString stringWithFormat:@"Authorization: %s", auth],
        @"-H", [NSString stringWithFormat:@"x-amz-date: %s", amzdate],
        @"-H", [NSString stringWithFormat:@"x-amz-content-sha256: %@",
                payloadHash],
        @"-w", @"\n%{http_code}", nil];
    free(auth);
    if (uploadFile) [args addObjectsFromArray:@[@"-T", uploadFile]];
    [args addObject:url];
    int code = 0;
    NSString *out = RunTask(@"/usr/bin/curl", args, nil, &code);
    NSRange nl = [out rangeOfString:@"\n" options:NSBackwardsSearch];
    if (httpStatus)
        *httpStatus = nl.location == NSNotFound ? 0
            : [[out substringFromIndex:nl.location + 1] intValue];
    return nl.location == NSNotFound ? out
        : [out substringToIndex:nl.location];
}

/* ---------- operations (return log text) ---------- */
static NSString *OpMount(NSDictionary *b, NSString *secret) {
    NSString *scheme = [b[@"protocol"] isEqualToString:@"smb"]
        ? @"smb" : @"https";
    int port = [b[@"port"] intValue];
    NSString *urlText = [NSString stringWithFormat:@"%@://%@%@%@",
        scheme, b[@"host"],
        port ? [NSString stringWithFormat:@":%d", port] : @"",
        [b[@"path"] length] ? b[@"path"] : @"/"];
    NSURL *url = [NSURL URLWithString:urlText];
    if (!url) return [NSString stringWithFormat:@"Bad URL: %@", urlText];
    CFArrayRef mounts = NULL;
    int rc = NetFSMountURLSync((__bridge CFURLRef)url, NULL,
        (__bridge CFStringRef)([b[@"user"] length] ? b[@"user"] : nil),
        (__bridge CFStringRef)([secret length] ? secret : nil),
        NULL, NULL, &mounts);
    if (rc != 0)
        return [NSString stringWithFormat:
            @"Mount failed (%d) for %@ — check host, path, and password "
             "in the Keychain entry for \"%@\".", rc, urlText, b[@"name"]];
    NSArray *paths = (__bridge_transfer NSArray *)mounts;
    NSString *where = paths.count ? paths[0] : @"(Finder sidebar)";
    if ([where isKindOfClass:[NSURL class]])
        where = [(NSURL *)where path];
    return [NSString stringWithFormat:@"Mounted %@ at %@ (Finder volume).",
            urlText, where];
}
static NSString *OpSftpSync(NSDictionary *b, BOOL upload) {
    NSString *dir = MirrorDir(b);
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
        withIntermediateDirectories:YES attributes:nil error:NULL];
    cm_bookmark cb = {0};
    cb.name = (char *)[b[@"name"] UTF8String];
    cb.protocol = "sftp";
    cb.host = (char *)[b[@"host"] UTF8String];
    cb.path = (char *)[b[@"path"] UTF8String];
    cb.user = (char *)[b[@"user"] UTF8String];
    cb.region = ""; cb.local_path = (char *)[dir UTF8String];
    cb.port = [b[@"port"] intValue];
    char *batch = cm_sftp_batch(&cb, upload ? 1 : 0);
    NSString *target = [b[@"user"] length]
        ? [NSString stringWithFormat:@"%@@%@", b[@"user"], b[@"host"]]
        : b[@"host"];
    NSMutableArray *args = [NSMutableArray arrayWithObjects:
        @"-oBatchMode=yes", @"-oStrictHostKeyChecking=accept-new", nil];
    if (cb.port) [args addObjectsFromArray:@[@"-P", @(cb.port).stringValue]];
    [args addObjectsFromArray:@[@"-b", @"-", target]];
    int code = 0;
    NSString *out = RunTask(@"/usr/bin/sftp", args, @(batch ?: ""), &code);
    free(batch);
    return [NSString stringWithFormat:
        @"SFTP mirror %@ %@ (exit %d). Mirror folder: %@\n%@",
        upload ? @"upload to" : @"download from", target, code, dir,
        [out length] > 2000 ? [out substringToIndex:2000] : out];
}
static NSString *OpS3Sync(NSDictionary *b, NSString *secret, BOOL upload) {
    NSString *dir = MirrorDir(b);
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
        withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![secret length])
        return @"S3 secret key missing — set it in the bookmark's "
                "password field (stored in Keychain).";
    NSMutableString *log = [NSMutableString string];
    if (!upload) {
        int status = 0;
        NSString *xml = S3Request(b, secret, @"GET", @"",
                                  @"list-type=2", nil, &status);
        if (status != 200)
            return [NSString stringWithFormat:
                @"S3 list failed (HTTP %d): %@", status,
                [xml length] > 500 ? [xml substringToIndex:500] : xml];
        /* keys between <Key> and </Key>; prefix strip */
        NSString *prefix = @"";
        NSArray *parts = [b[@"path"] componentsSeparatedByString:@"/"];
        if (parts.count > 2)
            prefix = [[parts subarrayWithRange:
                NSMakeRange(2, parts.count - 2)]
                componentsJoinedByString:@"/"];
        int fetched = 0;
        NSScanner *scan = [NSScanner scannerWithString:xml];
        while ([scan scanUpToString:@"<Key>" intoString:NULL] &&
               [scan scanString:@"<Key>" intoString:NULL]) {
            NSString *key = nil;
            if (![scan scanUpToString:@"</Key>" intoString:&key]) break;
            NSString *rel = key;
            if ([prefix length] && [rel hasPrefix:prefix])
                rel = [rel substringFromIndex:prefix.length];
            while ([rel hasPrefix:@"/"]) rel = [rel substringFromIndex:1];
            if (![rel length] || [rel hasSuffix:@"/"]) continue;
            int st = 0;
            NSString *body = S3Request(b, secret, @"GET", rel, nil, nil, &st);
            if (st != 200) {
                [log appendFormat:@"GET %@ failed HTTP %d\n", rel, st];
                continue;
            }
            NSString *dest = [dir stringByAppendingPathComponent:rel];
            [[NSFileManager defaultManager] createDirectoryAtPath:
                [dest stringByDeletingLastPathComponent]
                withIntermediateDirectories:YES attributes:nil error:NULL];
            [[body dataUsingEncoding:NSUTF8StringEncoding]
                writeToFile:dest atomically:YES];
            fetched++;
        }
        [log appendFormat:@"S3 mirror download: %d file(s) into %@",
             fetched, dir];
    } else {
        NSDirectoryEnumerator *en =
            [[NSFileManager defaultManager] enumeratorAtPath:dir];
        int sent = 0;
        for (NSString *rel in en) {
            NSString *full = [dir stringByAppendingPathComponent:rel];
            BOOL isDir = NO;
            [[NSFileManager defaultManager] fileExistsAtPath:full
                                                 isDirectory:&isDir];
            if (isDir) continue;
            int st = 0;
            S3Request(b, secret, @"PUT", rel, nil, full, &st);
            if (st == 200) sent++;
            else [log appendFormat:@"PUT %@ failed HTTP %d\n", rel, st];
        }
        [log appendFormat:@"S3 mirror upload: %d file(s) from %@", sent, dir];
    }
    return log;
}

/* ---------- GUI ---------- */
@interface AppDelegate : NSObject <NSApplicationDelegate, NSTableViewDataSource,
                                   NSTableViewDelegate>
@property NSMutableArray *bookmarks;
@property NSTableView *table;
@property NSTextView *logView;
@property NSTextField *nameField, *hostField, *pathField, *userField,
                      *portField, *regionField, *localField;
@property NSSecureTextField *secretField;
@property NSPopUpButton *protocolPop;
@property NSTextField *mechanismLabel;
@end

@implementation AppDelegate
- (void)log:(NSString *)text {
    NSString *line = [NSString stringWithFormat:@"%@\n", text];
    [self.logView.textStorage appendAttributedString:
        [[NSAttributedString alloc] initWithString:line]];
    [self.logView scrollRangeToVisible:
        NSMakeRange(self.logView.string.length, 0)];
}
- (NSDictionary *)selected {
    NSInteger row = self.table.selectedRow;
    return (row >= 0 && row < (NSInteger)self.bookmarks.count)
        ? self.bookmarks[row] : nil;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t {
    return self.bookmarks.count;
}
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c
            row:(NSInteger)row {
    NSDictionary *b = self.bookmarks[row];
    if ([c.identifier isEqualToString:@"name"]) return b[@"name"];
    if ([c.identifier isEqualToString:@"proto"])
        return @(cm_protocol_label([b[@"protocol"] UTF8String]));
    return b[@"host"];
}
- (void)tableViewSelectionDidChange:(NSNotification *)n {
    NSDictionary *b = [self selected];
    if (!b) return;
    self.nameField.stringValue = b[@"name"];
    self.hostField.stringValue = b[@"host"];
    self.pathField.stringValue = b[@"path"];
    self.userField.stringValue = b[@"user"];
    self.regionField.stringValue = b[@"region"];
    self.localField.stringValue = b[@"local"];
    self.portField.stringValue =
        [b[@"port"] intValue] ? [b[@"port"] stringValue] : @"";
    [self.protocolPop selectItemWithTitle:b[@"protocol"]];
    self.secretField.stringValue = KeychainGet(b[@"name"]) ?: @"";
    [self updateMechanism];
}
- (void)updateMechanism {
    NSString *p = self.protocolPop.titleOfSelectedItem;
    self.mechanismLabel.stringValue =
        @(cm_protocol_label([p UTF8String]));
}
- (NSDictionary *)formBookmark {
    return @{@"name": self.nameField.stringValue,
             @"protocol": self.protocolPop.titleOfSelectedItem ?: @"webdav",
             @"host": self.hostField.stringValue,
             @"path": self.pathField.stringValue,
             @"user": self.userField.stringValue,
             @"region": self.regionField.stringValue,
             @"local": self.localField.stringValue,
             @"port": @([self.portField.stringValue intValue])};
}
- (void)save:(id)sender {
    NSDictionary *b = [self formBookmark];
    cm_bookmark cb = {0};
    cb.name = (char *)[b[@"name"] UTF8String];
    cb.protocol = (char *)[b[@"protocol"] UTF8String];
    cb.host = (char *)[b[@"host"] UTF8String];
    cb.path = (char *)[b[@"path"] UTF8String];
    cb.user = (char *)[b[@"user"] UTF8String];
    cb.region = (char *)[b[@"region"] UTF8String];
    cb.local_path = (char *)[b[@"local"] UTF8String];
    cb.port = [b[@"port"] intValue];
    const char *reason = cm_bookmark_validate(&cb);
    if (reason) { [self log:[NSString stringWithFormat:
        @"Not saved: %s.", reason]]; return; }
    NSInteger row = self.table.selectedRow;
    if (row >= 0 && row < (NSInteger)self.bookmarks.count &&
        [self.bookmarks[row][@"name"] isEqualToString:b[@"name"]])
        self.bookmarks[row] = b;
    else {
        NSUInteger idx = [self.bookmarks indexOfObjectPassingTest:
            ^BOOL(NSDictionary *d, NSUInteger i, BOOL *stop) {
                return [d[@"name"] isEqualToString:b[@"name"]]; }];
        if (idx != NSNotFound) self.bookmarks[idx] = b;
        else [self.bookmarks addObject:b];
    }
    SaveBookmarks(self.bookmarks);
    KeychainSet(b[@"name"], self.secretField.stringValue);
    [self.table reloadData];
    [self log:[NSString stringWithFormat:@"Saved bookmark \"%@\" (%@).",
               b[@"name"], @(cm_protocol_label([b[@"protocol"] UTF8String]))]];
}
- (void)delete:(id)sender {
    NSDictionary *b = [self selected];
    if (!b) return;
    [self.bookmarks removeObject:b];
    SaveBookmarks(self.bookmarks);
    KeychainSet(b[@"name"], @"");
    [self.table reloadData];
    [self log:[NSString stringWithFormat:@"Deleted \"%@\".", b[@"name"]]];
}
- (void)connect:(id)sender {
    NSDictionary *b = [self selected] ?: [self formBookmark];
    NSString *secret = [self.secretField.stringValue length]
        ? self.secretField.stringValue : KeychainGet(b[@"name"]);
    [self log:[NSString stringWithFormat:@"Connecting \"%@\" — %@…",
               b[@"name"], @(cm_protocol_label([b[@"protocol"] UTF8String]))]];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSString *result;
        if (cm_protocol_is_mount([b[@"protocol"] UTF8String]))
            result = OpMount(b, secret);
        else if ([b[@"protocol"] isEqualToString:@"sftp"])
            result = OpSftpSync(b, NO);
        else
            result = OpS3Sync(b, secret, NO);
        dispatch_async(dispatch_get_main_queue(), ^{ [self log:result]; });
    });
}
- (void)upload:(id)sender {
    NSDictionary *b = [self selected] ?: [self formBookmark];
    if (cm_protocol_is_mount([b[@"protocol"] UTF8String])) {
        [self log:@"Mounted volumes write through Finder; no upload step."];
        return;
    }
    NSString *secret = [self.secretField.stringValue length]
        ? self.secretField.stringValue : KeychainGet(b[@"name"]);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSString *result = [b[@"protocol"] isEqualToString:@"sftp"]
            ? OpSftpSync(b, YES) : OpS3Sync(b, secret, YES);
        dispatch_async(dispatch_get_main_queue(), ^{ [self log:result]; });
    });
}
- (void)openLocal:(id)sender {
    NSDictionary *b = [self selected] ?: [self formBookmark];
    NSString *dir = cm_protocol_is_mount([b[@"protocol"] UTF8String])
        ? @"/Volumes" : MirrorDir(b);
    [[NSWorkspace sharedWorkspace] openFile:dir];
}
- (NSTextField *)fieldAt:(NSRect)r label:(NSString *)label
                  parent:(NSView *)parent secure:(BOOL)secure {
    NSTextField *lab = [[NSTextField alloc]
        initWithFrame:NSMakeRect(r.origin.x, r.origin.y + 22, r.size.width, 16)];
    lab.stringValue = label; lab.editable = NO; lab.bordered = NO;
    lab.backgroundColor = [NSColor clearColor];
    lab.font = [NSFont systemFontOfSize:11];
    lab.textColor = [NSColor secondaryLabelColor];
    [parent addSubview:lab];
    NSTextField *f = secure
        ? [[NSSecureTextField alloc] initWithFrame:r]
        : [[NSTextField alloc] initWithFrame:r];
    [parent addSubview:f];
    return f;
}
- (NSButton *)button:(NSString *)title at:(NSRect)r action:(SEL)action
              parent:(NSView *)parent {
    NSButton *btn = [[NSButton alloc] initWithFrame:r];
    btn.title = title; btn.bezelStyle = NSBezelStyleRounded;
    btn.target = self; btn.action = action;
    [parent addSubview:btn];
    return btn;
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    self.bookmarks = LoadBookmarks();
    NSRect frame = NSMakeRect(0, 0, 820, 560);
    NSWindow *win = [[NSWindow alloc] initWithContentRect:frame
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                   NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
        backing:NSBackingStoreBuffered defer:NO];
    win.title = kAppName;
    NSView *root = win.contentView;

    NSTextField *title = [[NSTextField alloc]
        initWithFrame:NSMakeRect(20, 512, 500, 28)];
    title.stringValue = @"CensusMount — remote storage, mounted or mirrored";
    title.font = [NSFont boldSystemFontOfSize:16];
    title.editable = NO; title.bordered = NO;
    title.backgroundColor = [NSColor clearColor];
    [root addSubview:title];

    NSScrollView *scroll = [[NSScrollView alloc]
        initWithFrame:NSMakeRect(20, 300, 400, 200)];
    self.table = [[NSTableView alloc] initWithFrame:scroll.bounds];
    for (NSArray *col in @[@[@"name", @"Name", @130],
                           @[@"proto", @"Mechanism", @170],
                           @[@"host", @"Host", @100]]) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:col[0]];
        c.title = col[1]; c.width = [col[2] doubleValue];
        [self.table addTableColumn:c];
    }
    self.table.dataSource = self; self.table.delegate = self;
    scroll.documentView = self.table;
    scroll.hasVerticalScroller = YES;
    [root addSubview:scroll];

    CGFloat fx = 440, fw = 170;
    self.nameField = [self fieldAt:NSMakeRect(fx, 470, fw, 24)
                             label:@"Name" parent:root secure:NO];
    self.protocolPop = [[NSPopUpButton alloc]
        initWithFrame:NSMakeRect(fx + fw + 10, 470, 180, 24)];
    [self.protocolPop addItemsWithTitles:@[@"webdav", @"smb", @"sftp", @"s3"]];
    self.protocolPop.target = self;
    self.protocolPop.action = @selector(updateMechanism);
    [root addSubview:self.protocolPop];
    NSTextField *pl = [[NSTextField alloc]
        initWithFrame:NSMakeRect(fx + fw + 10, 492, 180, 16)];
    pl.stringValue = @"Protocol"; pl.editable = NO; pl.bordered = NO;
    pl.backgroundColor = [NSColor clearColor];
    pl.font = [NSFont systemFontOfSize:11];
    pl.textColor = [NSColor secondaryLabelColor];
    [root addSubview:pl];
    self.hostField = [self fieldAt:NSMakeRect(fx, 420, fw, 24)
                             label:@"Host (hostname only)" parent:root secure:NO];
    self.portField = [self fieldAt:NSMakeRect(fx + fw + 10, 420, 80, 24)
                             label:@"Port (blank=default)" parent:root secure:NO];
    self.pathField = [self fieldAt:NSMakeRect(fx, 370, 360, 24)
        label:@"Path — /dav, /share, /remote/dir, or /bucket/prefix"
        parent:root secure:NO];
    self.userField = [self fieldAt:NSMakeRect(fx, 320, fw, 24)
        label:@"User / S3 access key ID" parent:root secure:NO];
    self.regionField = [self fieldAt:NSMakeRect(fx + fw + 10, 320, 120, 24)
        label:@"S3 region" parent:root secure:NO];
    self.secretField = (NSSecureTextField *)
        [self fieldAt:NSMakeRect(fx, 270, fw, 24)
                label:@"Password / S3 secret (Keychain)" parent:root secure:YES];
    self.localField = [self fieldAt:NSMakeRect(fx + fw + 10, 270, 190, 24)
        label:@"Mirror folder (blank=default)" parent:root secure:NO];
    self.mechanismLabel = [[NSTextField alloc]
        initWithFrame:NSMakeRect(fx, 238, 360, 18)];
    self.mechanismLabel.editable = NO; self.mechanismLabel.bordered = NO;
    self.mechanismLabel.backgroundColor = [NSColor clearColor];
    self.mechanismLabel.font = [NSFont boldSystemFontOfSize:12];
    [root addSubview:self.mechanismLabel];
    [self updateMechanism];

    [self button:@"Save Bookmark" at:NSMakeRect(20, 258, 130, 30)
          action:@selector(save:) parent:root];
    [self button:@"Delete" at:NSMakeRect(160, 258, 90, 30)
          action:@selector(delete:) parent:root];
    [self button:@"Connect / Sync Down" at:NSMakeRect(440, 196, 170, 32)
          action:@selector(connect:) parent:root];
    [self button:@"Sync Up (mirror)" at:NSMakeRect(620, 196, 150, 32)
          action:@selector(upload:) parent:root];
    [self button:@"Open in Finder" at:NSMakeRect(260, 258, 140, 30)
          action:@selector(openLocal:) parent:root];

    NSScrollView *logScroll = [[NSScrollView alloc]
        initWithFrame:NSMakeRect(20, 20, 780, 160)];
    self.logView = [[NSTextView alloc] initWithFrame:logScroll.bounds];
    self.logView.editable = NO;
    self.logView.font = [NSFont fontWithName:@"Menlo" size:11]
        ?: [NSFont systemFontOfSize:11];
    logScroll.documentView = self.logView;
    logScroll.hasVerticalScroller = YES;
    [root addSubview:logScroll];

    [win center];
    [win makeKeyAndOrderFront:nil];
    [self log:[NSString stringWithFormat:
        @"%@ %@ — WebDAV/SMB mount as Finder volumes; SFTP/S3 sync to a "
         "local mirror folder. No licence key. %lu bookmark(s).",
        kAppName, kVersion, (unsigned long)self.bookmarks.count]];
    if ([[[NSProcessInfo processInfo] arguments]
            containsObject:@"--gui-smoke"]) {
        printf("CensusMount GUI smoke OK\n");
        fflush(stdout);
        [NSApp terminate:nil];
    }
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    return YES;
}
@end

/* ---------- CLI ---------- */
static int SelfTest(void) {
    int fails = 0;
    unsigned char d[32]; char h[65];
    cm_sha256_once("abc", 3, d); cm_hex(d, 32, h);
    if (strcmp(h, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
        fails++;
    char *auth = cm_sigv4_authorization("GET", "/",
        "Action=ListUsers&Version=2010-05-08",
        "content-type:application/x-www-form-urlencoded; charset=utf-8\n"
        "host:iam.amazonaws.com\nx-amz-date:20150830T123600Z\n",
        "content-type;host;x-amz-date",
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "AKIDEXAMPLE", "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY",
        "us-east-1", "iam", "20150830T123600Z", "20150830");
    if (!auth || !strstr(auth, "5d672d79c15b13162d9279b0855cfba6789a8edb4c82c400e06b5924a6f2b5d7"))
        fails++;
    free(auth);
    if (!cm_protocol_is_mount("webdav") || cm_protocol_is_mount("s3"))
        fails++;
    printf("CensusMount selftest: %s\n", fails ? "FAIL" : "OK");
    return fails ? 1 : 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        for (int i = 1; i < argc; i++) {
            if (!strcmp(argv[i], "--version")) {
                printf("%s %s\n", CM_NAME, CM_VERSION);
                return 0;
            }
            if (!strcmp(argv[i], "--help")) {
                printf("%s %s — mount WebDAV/SMB as Finder volumes; "
                       "mirror SFTP/S3 to a local folder.\n"
                       "Usage: CensusMount [--version|--help|--selftest|"
                       "--probe URL]\n"
                       "No licence key or activation. macOS 10.15+.\n",
                       CM_NAME, CM_VERSION);
                return 0;
            }
            if (!strcmp(argv[i], "--selftest")) return SelfTest();
            if (!strcmp(argv[i], "--probe") && i + 1 < argc) {
                int code = 0;
                NSString *out = RunTask(@"/usr/bin/curl",
                    @[@"-sS", @"-o", @"/dev/null", @"-w", @"%{http_code}",
                      @(argv[i + 1])], nil, &code);
                printf("probe %s -> HTTP %s (curl exit %d)\n",
                       argv[i + 1], [out UTF8String], code);
                return (code == 0 && [out intValue] >= 200 &&
                        [out intValue] < 400) ? 0 : 1;
            }
        }
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        /* About panel identity is the product's */
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSMenu *menubar = [[NSMenu alloc] init];
        NSMenuItem *appItem = [[NSMenuItem alloc] init];
        [menubar addItem:appItem];
        NSMenu *appMenu = [[NSMenu alloc] initWithTitle:kAppName];
        [appMenu addItemWithTitle:
            [NSString stringWithFormat:@"About %@", kAppName]
            action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
        [appMenu addItem:[NSMenuItem separatorItem]];
        [appMenu addItemWithTitle:
            [NSString stringWithFormat:@"Quit %@", kAppName]
            action:@selector(terminate:) keyEquivalent:@"q"];
        appItem.submenu = appMenu;
        app.mainMenu = menubar;
        [app run];
        return 0;
    }
}
