# Zynko Production Program

This directory is the execution guide for taking Zynko from a prototype to a supported,
shippable v1. It is deliberately separate from the product and design documents:

| Document | Answers |
| --- | --- |
| [`../../Mobile Broadcast Camera Ecosystem Technical Documentation.md`](../../Mobile%20Broadcast%20Camera%20Ecosystem%20Technical%20Documentation.md) | What the product is and how it should work (source of product scope and architecture intent). |
| [`../../Build Roadmap.md`](../../Build%20Roadmap.md) | Which feature slices were planned and their original acceptance criteria. |
| **`docs/production/`** (this set) | What must be true to ship, in what order, how we prove it, and how we operate it. |

When the two older documents disagree with this set on production readiness, **this set wins**.
Feature scope still comes from the technical document; sequencing and release gates come from here.

## Documents

| File | Purpose |
| --- | --- |
| [`01-scope.md`](01-scope.md) | The v1 production scope, supported platforms, non-goals, NFRs, and open decisions. |
| [`02-current-state-audit.md`](02-current-state-audit.md) | Evidence-based audit of what is built, stubbed, broken, or missing as of 27 Nov 2026. |
| [`03-architecture-remediation.md`](03-architecture-remediation.md) | Target module boundaries, state/error/logging standards, and the refactor sequence. |
| [`04-production-roadmap.md`](04-production-roadmap.md) | Phased work packages (G0–G6), dependencies, exit evidence, and estimates. |
| [`05-quality-gates-ci.md`](05-quality-gates-ci.md) | Required CI checks, test strategy, coverage, performance budgets, and PR rules. |
| [`06-release-operations.md`](06-release-operations.md) | Versioning, signing, distribution, diagnostics, support, incident and rollback procedures. |
| [`07-risk-register.md`](07-risk-register.md) | Scored risks with mitigations, owners, triggers, and review cadence. |

## The one-paragraph status

At the initial production audit, the Rust core did not compile, 16 of 51 hub tests and 7 of 10 app
tests failed, CI was absent, and the desktop NDI implementation was Linux-only. G0 remediation and
CI have since started, and a shared Windows/macOS NDI loader is now in progress. The production
baseline and remaining work are tracked in the gate-specific evidence below; Windows/macOS NDI
runtime, packaging, and hardware verification remain open.

## How to use this program

1. Read `01-scope.md` and close the blocking product decisions listed there.
2. Run G0 in `04-production-roadmap.md` until the baseline is green and CI is enforcing it.
3. Do not start a later gate until the previous gate's exit evidence is attached to the repo.
4. Every work package must satisfy the Definition of Done in `05-quality-gates-ci.md`.
5. Keep the risk register current; review it at every gate.

## Status legend

Used throughout this set:

| Status | Meaning |
| --- | --- |
| **Implemented** | Code exists and the stated acceptance evidence is reproducible. |
| **Partial** | Happy path exists; verification, error handling, or a target platform is missing. |
| **Stub** | The API exists but returns a placeholder or unsupported result. |
| **Missing** | No implementation in the repository. |
| **Broken** | Code exists but does not build or pass its own tests. |

## Change control

This program is a living document set. Changes to scope, gates, or NFR targets require an
explicit decision recorded in `01-scope.md` and a corresponding update to `04-production-roadmap.md`.
Silent scope growth is the primary way projects of this shape fail.
