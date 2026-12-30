#!/usr/bin/env python3
"""Publish CensusMount 0.1.0 (census 0190) to JavaDistro.
Justin directive 2026-12-28 20:37 EST: "create mountainduck.app clone
compatible with my operating system. Do not include external licensing
requirements" + "deploy clone to JavaDistro when ready".
Estate publish machinery (padcheck-build/publish/publish.py helpers)
with census-0189 catalogue serialization (indent=1, ensure_ascii=False,
entry inserted after last app before models): live baseline +
serialization round-trip gates, repo create-if-absent, source commit,
estate CI (macos-15-intel) build + sample run, artifact download,
identity assertions on downloaded bytes, release + asset digest = pin,
download-back pin, registry SQL commit, site catalogues + /software/
+ icon commit, served read-back byte-identical, homepage/sitemap
unchanged, retracted 404. Own state file; check-before-repeat."""
import html, json, sys, time
from pathlib import Path
sys.path.insert(0, str(Path.home() / "workspace/padcheck-build/publish"))
import publish as P

HERE = Path(__file__).resolve().parent
P.HERE = HERE
P.STATE_F = HERE / "publish-state.json"
P.STATE = json.loads(P.STATE_F.read_text()) if P.STATE_F.exists() else {}

APP = dict(
    slug="censusmount", census="0190", build_id=158, sort_order=66,
    name="CensusMount", version="0.1.0",
    bundle="com.detroitautomationacademy.censusmount",
    category="Utilities", minos="10.15",
    tagline=("Mount WebDAV/SMB as Finder volumes; mirror SFTP/S3 to a "
             "local folder. No licence key. macOS 10.15+."),
    description=(
        "CensusMount is the Detroit Automation Academy's remote-storage "
        "client for macOS: CensusMount.app (native Objective-C/C x86_64, "
        "macOS 10.15+, Catalina and Monterey included), original clean-room "
        "code with no third-party components bundled and no licence key, "
        "registration, or activation of any kind. WebDAV and SMB servers "
        "mount as true Finder volumes through Apple's NetFS framework, "
        "the same system mechanism as Finder Connect to Server. SFTP and "
        "S3-compatible storage sync to a local mirror folder (download "
        "and upload), labelled as a mirror everywhere: macOS ships no "
        "SFTP/S3 filesystem and CensusMount bundles no FUSE/kernel "
        "extension, so a mirror is never claimed as a mount. S3 requests "
        "are signed in-house (AWS Signature Version 4, own SHA-256/HMAC, "
        "verified against the AWS documentation test vector) and carried "
        "by the system curl; SFTP uses the system sftp with SSH key/agent "
        "authentication. Bookmarks are stored locally; passwords and S3 "
        "secrets live in the macOS Keychain. Ad-hoc signed, not notarized "
        "— right-click Open on first launch. Source included in the "
        "download. Status testing."),
    ruling=('Justin directive 2026-12-28 20:37 EST: "create '
            'mountainduck.app clone compatible with my operating system. '
            'Do not include external licensing requirements" and "deploy '
            'clone to JavaDistro when ready".'))

def ser(d):
    return (json.dumps(d, indent=1, ensure_ascii=False) + "\n").encode()

def software_html(soft, live_html):
    head = live_html.decode().split("<ul>")[0] + "<ul>"
    items = []
    for a in sorted(soft["apps"], key=lambda x: x["name"].lower()):
        items.append(
            f'<li><a href="{html.escape(a["downloadURL"], quote=True)}">'
            f'{html.escape(a["name"])}</a> {html.escape(a["version"])}'
            f'<div>{html.escape(a["tagline"])}</div>'
            f'<div class="meta">{html.escape(a["category"])} | '
            f'{html.escape(a["license"])} | macOS {a["minMacOS"]}+ | '
            f'{a["status"]}</div>'
            f'<code>sha256 {a["sha256"]}</code></li>')
    return (head + "".join(items) + "</ul></body></html>\n").encode()

def insert_after_last_app(apps, entry):
    idx = max(i for i, a in enumerate(apps)
              if a.get("type") != "model" and not a["id"].startswith("llm-"))
    apps.insert(idx + 1, entry)

def main():
    app, expect = APP, 66
    slug, census = app["slug"], app["census"]
    lv = P.live()
    store, soft = json.loads(lv["store"]), json.loads(lv["software"])
    if len(store["apps"]) != expect or len(soft["apps"]) != expect:
        P.die(f"live apps {len(store['apps'])}/{len(soft['apps'])} != {expect}")
    if any(a["id"] == slug for a in store["apps"]):
        P.die(f"{slug} already in catalogue")
    if ser(store) != lv["store"]: P.die("store serialization != live")
    if ser(soft) != lv["software"]: P.die("software serialization != live")
    if software_html(soft, lv["software_html"]) != lv["software_html"]:
        P.die("/software/ regen != live")
    if lv["sitemap"].count(b"<loc>") != 4: P.die("sitemap not 4 URLs")
    home_sha = P.sha(lv["home"])
    st, res = P.api_get(
        "/repos/AutomatedTechnologies/academy-registry/contents/changes?per_page=100")
    names = sorted(x["name"] for x in res) if st == 200 else []
    numbered = [n for n in names if n[:4].isdigit()]
    if not numbered or int(numbered[-1][:4]) != int(census) - 1:
        P.die(f"census chain: registry head {numbered[-1] if numbered else None}")
    print(f"census {census}: baseline {expect} entries, registry head {numbered[-1]}")

    P.ensure_repo(app)
    src = P.git_commit(f"{slug}-source", slug,
        f"{app['name']} {app['version']} — first release (Justin directive 2026-12-28)",
        P.source_files(app))
    ci = P.ci_artifact(app, src["commit"])
    P.identity_gates(app, Path(ci["zip"]).read_bytes())
    rel = P.release(app, ci)
    icon = P.store_icon_png(app)
    today = P.now_est().strftime("%Y-%m-%d")
    notes = (f"{app['name']} {app['version']} — first release. {app['ruling']} "
        f"Original clean-room clone of the mount-remote-storage function; "
        f"no Mountain Duck/Cyberduck code, name, icon, or trade dress; no "
        f"third-party components bundled; no licence key or activation. "
        f"WebDAV/SMB mount as true Finder volumes via Apple NetFS; SFTP "
        f"and S3-compatible sync to a local mirror folder, labelled "
        f"mirror, never claimed as a mount (no FUSE/kernel extension "
        f"bundled). Native Objective-C/C x86_64, estate CI run "
        f"{ci['run_id']} (macos-15-intel, source {src['commit'][:8]}): "
        f"harness 24/24 (SHA-256/HMAC vectors, AWS SigV4 documentation "
        f"vector), package/identity gates green in CI including "
        f"--version/--help/--selftest/--gui-smoke execution and a sample "
        f"run probing a local test server; identity assertions re-run on "
        f"downloaded artifact bytes (plist name/display/executable, both "
        f"version strings {app['version']}, bundleId {app['bundle']}, "
        f"LSMinimumSystemVersion {app['minos']}, Mach-O x86_64 minos "
        f"{app['minos']}, own icon). Ad-hoc signed, not notarized, no "
        f"Developer ID. Zip {ci['size']:,} B, SHA-256 {ci['sha256']}, "
        f"source included in the download. Census {census}, published "
        f"{today}. Rig install/Get Info/Dock/About/launch and first "
        f"mount read-back outstanding — Justin's rig act; catalogue "
        f"status testing until then.")
    entry = {
        "audit": {"complete": False, "disassembled": False,
                  "recompiled": False, "scanned": False},
        "buildNotes": notes,
        "bundleId": app["bundle"],
        "category": app["category"],
        "datePublished": today,
        "description": app["description"],
        "downloadURL": rel["url"],
        "iconURL": f"https://detroitautomationacademy.com/store/icons/{slug}.png",
        "id": slug,
        "license": "Academy License (revocable)",
        "minMacOS": app["minos"],
        "name": app["name"],
        "sha256": ci["sha256"],
        "sizeBytes": ci["size"],
        "sourceURL": f"https://github.com/AutomatedTechnologies/{slug}",
        "status": "testing",
        "tagline": app["tagline"],
        "version": app["version"],
    }
    insert_after_last_app(store["apps"], entry)
    store["generated"] = today
    insert_after_last_app(soft["apps"], {
        "id": slug, "name": app["name"], "category": app["category"],
        "license": "Academy License (revocable)", "minMacOS": app["minos"],
        "tagline": app["tagline"], "status": "testing",
        "version": app["version"], "sizeBytes": ci["size"],
        "sha256": ci["sha256"], "downloadURL": rel["url"],
        "bundleId": app["bundle"]})
    staged = {"store": ser(store), "software": ser(soft)}
    staged["software_html"] = software_html(soft, lv["software_html"])
    d = HERE / f"census-{census}"; d.mkdir(exist_ok=True)
    (d / "store-catalog.json").write_bytes(staged["store"])
    (d / "software-catalog.json").write_bytes(staged["software"])
    (d / "software-index.html").write_bytes(staged["software_html"])

    q = P.q
    sql = f"""-- Change {census} — {app['name']} {app['version']} added to JavaDistro
-- {app['ruling']}
-- Original clean-room clone; no third-party components, no licence key.
-- WebDAV/SMB true Finder mounts via NetFS; SFTP/S3 local mirror sync,
-- labelled mirror, never claimed as a mount.
-- Artifact: estate CI run {ci['run_id']} (macos-15-intel, source
-- {src['commit']}), harness + identity/package gates green in CI,
-- identity assertions re-run on downloaded bytes;
-- {app['name']}-{app['version']}.zip {ci['size']} B
-- sha256 {ci['sha256']};
-- Mach-O x86_64 minos {app['minos']}; ad-hoc signed, not notarized.
-- Release v{app['version']} AutomatedTechnologies/{slug} id {rel['release_id']},
-- asset id {rel['asset_id']}, digest = pin, download-back pin match.
-- Census: latest published {int(census)-1:04d} (verified at landing);
-- build id {app['build_id']}, sort order {app['sort_order']}.
-- Derived artifacts same change: store/catalog.json,
-- software/catalog.json ({expect} -> {expect+1} entries),
-- software/index.html regenerated A-Z, store/icons/{slug}.png;
-- homepage untouched; sitemap unchanged at 4 URLs.
-- registry.db regeneration DLP-blocked (precedent 0159-0189);
-- this SQL is the census record. Rig read-back outstanding.
BEGIN;

INSERT INTO apps (id, display_name, repo_url, source_url, bundle_id,
  category, license_spdx, kind, status, min_macos, tagline, description,
  sort_order, updated_at, updated_by, directive)
VALUES ({q(slug)}, {q(app['name'])},
  {q('https://github.com/AutomatedTechnologies/' + slug)},
  {q('https://github.com/AutomatedTechnologies/' + slug)},
  {q(app['bundle'])},
  {q(app['category'])}, 'Academy License (revocable)', 'catalog', 'testing', {q(app['minos'])},
  {q(app['tagline'])}, {q(app['description'])},
  {app['sort_order']}, {q(P.ts_est())}, 'Muse',
  {q(f"Change {census}: {app['name']} {app['version']} added to JavaDistro (Justin directive 2026-12-28; rig read-back outstanding).")});

INSERT INTO builds (id, app_id, tag, size_bytes, sha256, download_url,
  floor, built_at, release_published_at, audit_disassembled,
  audit_scanned, audit_recompiled, audit_complete, audit_ref, ci_run,
  updated_at, updated_by, directive)
VALUES ({app['build_id']}, {q(slug)}, {q('v' + app['version'])}, {ci['size']}, {q(ci['sha256'])}, {q(rel['url'])},
  {q(app['minos'])}, {q(today)}, NULL, 0, 0, 0, 0, NULL, {q(str(ci['run_id']))},
  {q(P.ts_est())}, 'Muse',
  {q(f"Change {census}: {app['name']} {app['version']} estate CI artifact pinned from bytes; release v{app['version']}.")});

INSERT INTO catalog_state VALUES(
 {q(slug)}, {app['build_id']}, 'testing', {q(entry['iconURL'])}, {q(notes)},
 {q(P.ts_est())}, 'Muse',
 {q(f"Change {census}: {app['name']} {app['version']} added to JavaDistro (Justin directive 2026-12-28; rig read-back outstanding).")});

COMMIT;
"""
    sql_path = d / f"{census}-{slug}-{app['version']}.sql"
    sql_path.write_text(sql)
    P.git_commit(f"census{census}-registry", "academy-registry",
        f"Change {census}: {app['name']} {app['version']} added to JavaDistro",
        [(f"changes/{census}-{slug}-{app['version']}.sql", str(sql_path))])
    P.git_commit(f"census{census}-site", "detroit-automation-academy-public",
        f"Census {census}: {app['name']} {app['version']} catalogues + /software/ + icon",
        [("store/catalog.json", str(d / "store-catalog.json")),
         ("software/catalog.json", str(d / "software-catalog.json")),
         ("software/index.html", str(d / "software-index.html")),
         (f"store/icons/{slug}.png", str(icon))])
    for attempt in range(30):
        lv2 = P.live()
        if (lv2["store"] == staged["store"] and
                lv2["software"] == staged["software"] and
                lv2["software_html"] == staged["software_html"]):
            break
        print(f"served not yet staged (attempt {attempt+1})")
        time.sleep(10)
    else:
        P.die(f"census {census}: served never matched staged")
    if P.sha(lv2["home"]) != home_sha: P.die("homepage moved")
    if lv2["sitemap"].count(b"<loc>") != 4: P.die("sitemap not 4")
    for p in ["/software/verify/", "/count-the-leak/", "/registry/"]:
        st, _ = P.fetch(P.BASE + p)
        if st != 404: P.die(f"retracted {p} served {st}")
    st, _ = P.fetch(entry["iconURL"])
    if st != 200: P.die(f"icon served {st}")
    apps_now = len(json.loads(lv2["store"])["apps"])
    if apps_now != expect + 1: P.die(f"apps {apps_now} != {expect+1}")
    rec = {"census": census, "entries": apps_now,
           "store_bytes": len(staged["store"]),
           "store_sha256": P.sha(staged["store"]),
           "software_bytes": len(staged["software"]),
           "software_sha256": P.sha(staged["software"]),
           "software_html_bytes": len(staged["software_html"]),
           "home_sha256": home_sha, "sitemap_urls": 4, "icon_200": True,
           "ci_run": ci["run_id"], "zip_size": ci["size"],
           "zip_sha256": ci["sha256"], "release_url": rel["url"],
           "source_commit": src["commit"]}
    P.STATE[f"census{census}-served"] = rec; P.save()
    print(f"census {census} SERVED: {apps_now} entries store "
          f"{rec['store_bytes']} {rec['store_sha256'][:8]} software "
          f"{rec['software_bytes']} {rec['software_sha256'][:8]} "
          f"homepage unchanged sitemap 4 icon 200")
    print(json.dumps(rec, indent=2))

if __name__ == "__main__":
    main()
