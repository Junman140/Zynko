# Gate Evidence

Each production gate (G0–G6) closes with evidence committed here, under a subdirectory named for
the gate (for example `G0/`, `G1/`).

Recommended contents per gate:

- `README.md` — summary: gate, date, commit SHA, environment, result, waivers.
- Command output or logs (text), with secrets redacted.
- Screenshots or recordings for UI/device evidence.
- Benchmark/soak reports.
- Device-matrix rows (device, OS, feature, verdict, notes).
- Links to the issues/PRs that closed each work package.

Rules:

- Never commit tokens, PINs, fingerprints, media, or personal data.
- Record failures honestly; a gate does not close by hiding them.
- Reference the evidence from `04-production-roadmap.md` and the release notes.

G0 execution is underway. See [`G0/README.md`](G0/README.md) for completed local checks and the remaining closure work.
G1 architecture work has started under the project owner's written gate waiver. See [`G1/README.md`](G1/README.md) for architecture extraction and verification evidence; G1 remains open.
G2 Windows/macOS NDI loader work has started on the critical path. See [`G2/README.md`](G2/README.md) for implementation status, Linux validation, and outstanding platform runtime evidence.
PW-3.1 Android USB-C clean-output implementation has started under the owner's instruction to continue through the roadmap. See [`G3/README.md`](G3/README.md); device validation and iOS implementation remain open, and G3 is not closed.
