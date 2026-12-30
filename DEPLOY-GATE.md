# CensusMount 0.1.0 — deploy gate (2026-12-28)

Status: **working** — build complete and locally verified; deploy
blocked on one named gate only Justin can clear.

## The gate

GitHub write access. Both routes measured 2026-12-28 ~20:50 EST:

- Estate helper (custom.github-release-ops, 'automation' PAT):
  `401 Bad credentials` — token expired 2026-12-27, regeneration
  pending (secure update flow opened 2026-12-26, submission not
  recorded).
- GitHub MCP connector (connected as smit4786, reads work, private
  academy-registry readable, head = census 0189 commit b2cbdbbd):
  writes return `403 Resource not accessible by integration` —
  tested on create_repository (AutomatedTechnologies/censusmount)
  and push_files (AutomatedTechnologies/distro). Nothing partial
  landed: no censusmount repo exists, distro head unchanged.

Justin clears it by regenerating the 'automation' PAT (or granting
the Muse GitHub App write access to the estate repos). No second
ask on the deploy itself: his 2026-12-28 20:37 EST directive
("deploy clone to JavaDistro when ready") is the standing yes.

## Ready to run the moment the gate clears

`python3 ~/workspace/censusmount/publish_censusmount.py` — census
0190, build id 158, sort order 66, baseline 66 entries verified live
with census-0189 serialization round-trip (store/software indent=1
ensure_ascii=False, /software/ regen byte-identical, sitemap 4).
It does: repo create-if-absent, source commit, estate CI
(macos-15-intel) harness + package/identity gates + sample run
(local test server probe, --version, --selftest, --gui-smoke),
artifact download, identity assertions on downloaded bytes, release
v0.1.0 + asset digest = pin, download-back pin, registry SQL
(changes/0190-censusmount-0.1.0.sql), site store/software catalogues
+ /software/index.html + store icon, served read-back
byte-identical, homepage unchanged, sitemap 4, retracted 404s.
GitHub write cards expire ~30 min — run with Justin present.

Fallback if only MCP write access is granted (no PAT): source +
workflow staged at /tmp/cm-push (censusmount/ + censusmount-build
workflow in distro repo, CI self-releases censusmount-0.1.0 with
GITHUB_TOKEN); registry/site pushes via push-files (UTF-8 only —
icon PNG cannot ride it; iconURL stays empty, Mountain Duck
precedent, until a binary route exists).

## Built and verified locally

- CensusMount 0.1.0, native Objective-C/C, macOS 10.15+ x86_64
  (Catalina 10.15.8 rig and Monterey both covered).
- WebDAV/SMB: true Finder volume mounts via Apple NetFS.
  SFTP/S3-compatible: local mirror folder sync, labelled mirror,
  never claimed as a mount. No FUSE/kernel extension, no
  third-party components, no licence key or activation.
- Harness 24/24 (SHA-256/HMAC vectors, AWS SigV4 documentation
  vector, URL/bookmark/SFTP-batch/validation). Package gates 17/17
  portable (plist identity, icon, deterministic zip); Mach-O,
  execution, and identity-on-bytes gates run in macOS CI at publish.
- Original name/icon (twin peaks over a volume bar); no Mountain
  Duck/Cyberduck code, name, icon, or trade dress.
