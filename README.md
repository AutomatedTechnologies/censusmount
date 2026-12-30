# CensusMount

Mount remote storage in Finder — or mirror it locally, labelled
honestly. Detroit Automation Academy, JavaDistro catalogue.

- **WebDAV / SMB**: true Finder volume mounts via Apple NetFS.
- **SFTP / S3-compatible**: local mirror folder with sync down/up
  (macOS has no built-in SFTP/S3 filesystem; no FUSE/kernel
  extension is bundled). S3 requests signed in-house (SigV4).
- No licence key, no activation, no third-party components bundled.
- Passwords/secrets in the macOS Keychain.
- macOS 10.15+ x86_64 (Catalina and Monterey included).
  Ad-hoc signed, not notarized — right-click Open first launch.

Build: `sh build.sh` (harness + package/identity gates; the Mach-O
is built on macOS, estate CI `macos-15-intel`).
CLI: `CensusMount --version | --help | --selftest | --probe URL`.

See `docs/mechanism.md` for the mount-vs-mirror mechanism in full.
Source included in the download. Academy License (revocable).
