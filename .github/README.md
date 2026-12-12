# CI workflows

The workflows run on the Gitea instance at git.manymath.com (the artifact
upload step uses the Gitea-compatible `gitea-upload-artifact` action), with
GitHub serving as a mirror only.

| Workflow | Covers |
| --- | --- |
| `ci-core.yml` | Rust workspace tests, wasm target check, compat matrix freshness, pure-Dart package tests |
| `ci-product.yml` | Canonical app tests, shared UI tests, ManyKee.com distribution build and verification |
| `ci-native.yml` | Linux desktop integration tests for the legacy native host |
| `ci-web.yml` | Chrome extension build and Puppeteer end-to-end tests |

## ManyUI dependency

The canonical app depends on ManyUI through git dependencies, pinned to a full
commit SHA in the root `pubspec.yaml` and `apps/ManyKee/pubspec.yaml`. ManyUI is
not published yet, so for now it comes from the ManyMath Gitea
(ssh://git@ssh.manymath.com:2222/sneurlax/manyui.git). `flutter pub get`
fetches it over SSH, so a build, and each workflow, needs an SSH key with read
access to that repository. When ManyUI moves, update every `ref:` in the same
commit so the pins cannot drift apart.
