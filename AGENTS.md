# AI English Studio · Repository Guide

## Scope and sources
- Follow the authorized stage and preserve user data. Product intent: [Product principles](docs/design/PRODUCT_PRINCIPLES.md), [Teaching rules](docs/design/TEACHING_RULES.md), [Learning evidence](docs/design/LEARNING_EVIDENCE.md). Stage exceptions and crosswalk: [Design alignment](docs/dev/DESIGN_ALIGNMENT.md) and [Roadmap](docs/dev/ROADMAP.md).
- Keep the native SwiftUI + GRDB/SQLite + XcodeGen route. Keep device, course, database, and user-recording boundaries. Offline learning and recovery must not gain an online dependency.
- No P4 implementation until P3.1 real-device acceptance and a separate P4 teaching design discussion. Do not add courses, AI, or adaptive/FSRS scope in P3.1.

## Pre-merge checks
- Run Windows engineering guards and the macOS Actions native gates; inspect named XCTest results for skips/failures. Windows smoke does not replace simulator testing. Simulator does not replace real iPhone sound, microphone, permissions, or offline validation.
- Use append-only, versioned migrations and independently authored prior-state fixtures. All upgrades must retain P0/P1/P2 paths and recordings, P3 progress, stable identifiers, and legitimate local metadata. Do not erase an unknown or damaged store.
- Commit only approved originals and licensed fixtures; never include personal recording, transcript, SQLite state, signing credentials, model weights, or machine-local paths. Exact media paths and digest allowlists matter.
- Preserve the existing P3 bundle ID and local-signing workflow for candidates. Do not sign, release or deploy without authorization. Record code review and separate product-design review, fixes/retests, exact commit, workflow, checksum, and untested device items.
