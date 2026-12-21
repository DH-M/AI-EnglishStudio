# AI English Studio · Repository Guide

## Scope and sources
- Follow the authorized stage and preserve user data. Product intent: [Product principles](docs/design/PRODUCT_PRINCIPLES.md), [Teaching rules](docs/design/TEACHING_RULES.md), [Learning evidence](docs/design/LEARNING_EVIDENCE.md). Stage exceptions and crosswalk: [Design alignment](docs/dev/DESIGN_ALIGNMENT.md) and [Roadmap](docs/dev/ROADMAP.md).
- Keep the native SwiftUI + GRDB/SQLite + XcodeGen route. Keep device, course, database, and user-recording boundaries. Offline learning and recovery must not gain an online dependency.
- ENG-P4.0 visual and guided interaction baseline has been approved. ENG-P4.1 adds native Today, Explore and My Room welcome, object discovery and free exploration only. Follow [07B reconciliation](docs/dev/P4.1-07B-RECONCILIATION.md). Do not start new microphone capture or infer proficiency from exposure; preserve existing recording and course paths. The user accepted P4.1 on iPhone 12. ENG-P4.2.0 allows only the isolated S04a/S05 native prototype and synthetic rewards. No production learning or recording writes, no P4.2.1 before user prototype review. See [07C engineering review](docs/dev/P4.2.0-DESIGN.md).

## Pre-merge checks
- Run Windows engineering guards and the macOS Actions native gates; inspect named XCTest results for skips/failures. Windows smoke does not replace simulator testing. Simulator does not replace real iPhone sound, microphone, permissions, or offline validation.
- Use append-only, versioned migrations and independently authored prior-state fixtures. All upgrades must retain P0/P1/P2 paths and recordings, P3 progress, stable identifiers, and legitimate local metadata. Do not erase an unknown or damaged store.
- Commit only approved originals and licensed fixtures; never include personal recording, transcript, SQLite state, signing credentials, model weights, or machine-local paths. Exact media paths and digest allowlists matter.
- Preserve the existing P3 bundle ID and local-signing workflow for candidates. Do not sign, release or deploy without authorization. Record code review and separate product-design review, fixes/retests, exact commit, workflow, checksum, and untested device items.
