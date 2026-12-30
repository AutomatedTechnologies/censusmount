# CensusMount mechanism — what is a mount and what is not

CensusMount 0.1.0, Detroit Automation Academy. Original clean-room
code. No third-party components are bundled, no licence key or
activation exists, and no Mountain Duck/Cyberduck code, name, icon,
or trade dress is used.

## True Finder volume mounts

- **WebDAV** (https) and **SMB** mount as real Finder volumes through
  Apple's NetFS framework (`NetFSMountURLSync`), the same system
  mechanism as Finder → Go → Connect to Server. Files are read and
  written in place on the server; nothing is copied locally first.

## Local mirror folders (sync, not a mount)

macOS ships no SFTP or S3 filesystem, and mounting either as a
volume requires a FUSE/kernel extension. CensusMount bundles no
such extension — that is the external-licensing and kernel-trust
dependency this product exists to avoid. Instead:

- **SFTP** syncs a remote directory to a local mirror folder with
  the system `/usr/bin/sftp` (SSH key/agent authentication,
  `BatchMode=yes`). Sync down downloads; Sync up uploads.
- **S3-compatible** storage syncs a bucket/prefix to a local mirror
  folder. Requests are signed in-house (AWS Signature Version 4,
  own SHA-256/HMAC implementation, verified against the AWS
  documentation test vector) and transported by the system
  `/usr/bin/curl` over HTTPS.

The UI and catalogue label these "local mirror folder (sync, not a
mount)" everywhere. A mirror is never claimed as a mount.

## Credentials

Passwords and S3 secret keys are stored in the macOS Keychain
(service "CensusMount", account = bookmark name), never in the
bookmark file. Bookmarks live in
`~/Library/Application Support/CensusMount/bookmarks.tsv`.

## System floor

macOS 10.15 (Catalina) x86_64 and later, including Monterey.
Native Objective-C/C, ad-hoc signed, not notarized — right-click
Open on first launch.
