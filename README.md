# Auto Complete Loop

**v4.31.0**

AI coding completion framework. Built-in Ralph Loop + DoD/SPEC/TDD/Fresh Context Verification to ensure AI finishes the job — with frozen acceptance tests, fail-closed quality gates, a lesson memory loop that turns failures into next-run conditions, spec provenance contracts, an append-only decision log where every decision must carry a reason, and stuck-pattern detection (oscillation / diminishing returns).

## Installation

```bash
claude plugins install /path/to/auto-complete-loop
```

## Quick Start

```bash
# Build a full project from one sentence (solo - no codex needed)
/full-auto-solo Make a community site with auth, posts, and comments

# Build with codex code review (requires codex-cli)
/full-auto Make a todo app with categories and due dates

# One-line requirement → implementation-ready planning docs + frozen acceptance tests
/plan-docs-full A web dashboard where students track daily study goals

# Review existing code (solo)
/code-review-loop-solo --rounds 3 src/

# Review with codex
/code-review-loop --rounds 3 src/
```

## Review Modes: Choose Your Setup

Pick the mode that matches your environment:

| Mode | External AI | Best For |
|------|------------|----------|
| **Solo** | None | No setup needed. Claude switches roles for multi-perspective analysis |
| **2-Way (codex)** | codex-cli | Stronger review - codex provides independent perspective |
| **3-Way (dual)** | codex-cli ×2 (1st + 2nd pass) | Strongest - split-dimension independent review |
| **Agent Teams** | None (Claude teammates) | Independent reviewers that challenge each other; requires `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` |

### Command Matrix

| Feature | Solo | 2-Way (codex) | 3-Way (dual, codex×2) | Agent Teams |
|---------|------|--------------|----------------------|-------------|
| **Full project** | `/full-auto-solo` | `/full-auto` | — | `/full-auto-teams` |
| **Code review** | `/code-review-loop-solo` | `/code-review-loop` | `/code-review-loop-dual` | — (via `/full-auto-teams` Phase 3) |
| **Planning (PM + docs + gates)** | `/plan-docs-full --mode solo` | `/plan-docs-full` | `/plan-docs-full --mode dual` | `/plan-docs-full --mode teams` |
| **Planning docs (refine only)** | `/plan-docs-auto-solo` | `/plan-docs-auto` | `/plan-docs-auto-dual` | — |
| **Release polish** | `/polish-for-release-solo` | `/polish-for-release` | `/polish-for-release-dual` | — |

### How Solo Mode Works

Claude plays multiple roles with **strictly separated perspectives**:

**Code Review (3 parallel subagents; fallback: 3-pass sequential)**:
```
Agent 1 [Security + Error Expert]   SEC, ERR only   ┐
Agent 2 [Data + Performance Expert] DATA, PERF only ├─ run in parallel
Agent 3 [SPEC Compliance Expert]    CODE, IMPL only ┘
        → main Claude merges + dedups findings
```
Each agent reads the code fresh with a single focused lens. Prevents perspective contamination. If the Agent tool is unavailable, falls back to the same split as sequential passes.

**Planning Docs (fresh-context reviewer subagent)**:
```
[Writer]            Drafts the document
[Fresh-context Agent] Reads only the file: "How would this fail in production?"
[Writer]            Addresses the findings
                    Repeats until a round has no new Critical/High
```
The reviewer never sees the writing conversation, so it judges what is written, not what was intended. Falls back to self-review only if the Agent tool is unavailable.

**Release Polish (dual-role)**:
```
[Executor] Analyzes and fixes
[Verifier] "Did this fix introduce new problems?"
```

## Use Cases

### "I have an idea, make it real"
```bash
/full-auto-solo Build a recipe sharing app with user profiles, recipe CRUD, and search
```
Runs 5 phases: PM Planning, Doc Planning, Implementation, Code Review, Verification.

### "Plan first, implement later"
```bash
/plan-docs-full A habit tracker with streaks and weekly reports
```
PM Planning + Doc Planning only, with **6 strict gates** (spec-completeness, doc-completeness, doc-consistency, definition-conflict, spec-to-tests, acceptance-freeze). Output: overview.md + planning docs + SPEC.md + smoke scripts + **frozen acceptance tests** (red at this point — TDD red→green). Then run `/full-auto --start-phase 2` or `/implement-docs-auto`.

### "Review my existing codebase"
```bash
# Quick 3-round review
/code-review-loop-solo --rounds 3 src/

# Until zero critical/high issues
/code-review-loop --goal "CRITICAL/HIGH 0" src/auth/

# Interactive mode
/code-review-loop --interactive src/
```

### "I have planning docs, implement them"
```bash
/implement-docs-auto overview.md README.md
```

### "Refine my planning docs before coding"
```bash
/plan-docs-auto-solo overview.md README.md
```

### "Polish before release"
```bash
/polish-for-release-solo
```

### "Add E2E tests to existing project"
```bash
/add-e2e docs/
```

## All Commands

### Project Lifecycle
| Command | Description |
|---------|-------------|
| `/full-auto <req>` | End-to-end automation (codex review) |
| `/full-auto-teams <req>` | End-to-end with Agent Teams 3-way review + Live Testing |
| `/full-auto-solo <req>` | End-to-end with Claude multi-perspective (no external AI) |
| `/implement-docs-auto <def> <docs>` | Implement planning docs to code |

### Code Review
| Command | Description |
|---------|-------------|
| `/code-review-loop [opts] <scope>` | Iterative review with codex |
| `/code-review-loop-dual [opts] <scope>` | 3-way: codex ×2 |
| `/code-review-loop-solo [opts] <scope>` | Claude multi-perspective: 3 parallel subagents (fallback: 3-pass sequential) |

Options: `--rounds N` (default 3), `--goal "condition"`, `--interactive`

### Planning
| Command | Description |
|---------|-------------|
| `/plan-docs-full <req>` | One-line requirement → PM Planning + Doc Planning + SPEC + smoke scripts + frozen acceptance tests, 6 strict gates (`--mode solo\|codex\|teams\|dual`) |
| `/plan-docs-auto <def> <docs>` | Doc refinement with codex debate |
| `/plan-docs-auto-dual <def> <docs>` | 3-way: codex ×2 + Claude |
| `/plan-docs-auto-solo <def> <docs>` | Fresh-context reviewer subagent (no external AI) |

### Release
| Command | Description |
|---------|-------------|
| `/polish-for-release [def] [docs]` | Pre-release polish with codex |
| `/polish-for-release-dual [def] [docs]` | 3-way advisory |
| `/polish-for-release-solo [def] [docs]` | Claude dual-role (executor + verifier) |

### Utilities
| Command | Description |
|---------|-------------|
| `/check-docs [--mode codex\|solo] [dir]` | Doc consistency check — 4 script gates (doc-consistency, doc-code-check, definition-conflict, clarification-gate) + AI semantic review, gate-recorded DoD |
| `/add-e2e [dir]` | Add E2E tests from docs or code analysis |

> ℹ️ 제품 발견 도구(`/interview-prep`, `/interview-summary`, `/post-analysis`)는 v4.0.0에서 별도 플러그인 [product-discovery](https://github.com/vp-k/product-discovery)로 분리되었습니다.

## Architecture

### Full-Auto Pipeline (5 Phases)

```
Phase 0: PM Planning      User approval (only interaction point)
    |  API list, data models, key flows, page list
    v
Phase 1: Doc Planning     Document refinement + smoke scripts + acceptance tests
    |  SPEC.md, docs/DESIGN.md (frontend), tests/api-smoke.sh, tests/acceptance/ (frozen, red — TDD)
    |  Hard gates: spec-completeness, clarification-gate, smoke scripts must exist
    v
Phase 2: Implementation   TDD coding + per-document depth check
    |  implementation-depth after each document
    v
Phase 3: Code Review      Multi-perspective (codex / solo 3 subagents)
    |  IMPL: STUB/SCHEMA/MISSING/HARDCODE/FLOW
    |  code-review-findings gate (0-finding rounds must still be recorded)
    v
Phase 4: Verification     runtime-gate + live-testing + acceptance-gate
    |  layer-coverage + Launch Readiness
```

**Phase 4 in detail**: `runtime-gate` boots the server once and runs all 3 smoke checks (smoke-check + integration-smoke + functional-flow) in a single pass. The **live-testing** skill then drives the real app (browser/curl/Maestro) as a user, auto-fixing LIVE-CRITICAL/HIGH findings; `live-testing-gate` blocks completion while any remain open. `acceptance-gate` verifies the frozen acceptance tests' hash integrity and runs them — they must be **green** now (red→green). `layer-coverage` checks that every declared layer (frontend/backend) actually exists on the filesystem. On **Large** projects only, the fresh-context **verification-auditor** agent additionally cross-checks the recorded evidence against the Test Plan — it is **advisory (observation-only)**: it audits and reports, and never sets a gate result.

### Acceptance Freeze & Gate (TDD red→green, 3중 방어선)

Planning (Phase 1 / `/plan-docs-full`) generates executable acceptance tests from SPEC's acceptance criteria into `tests/acceptance/` (with `run.sh`), then **freezes them by hash** (`acceptance-freeze` → `tests/acceptance/.manifest.json`) — **and freezes the SPEC file's hash alongside them** (v4.8.0). At freeze time the tests are **red — that is correct** (the app doesn't exist yet). Implementation must turn them green without touching them.

Three lines of defense keep the tests honest:

1. **protect-files-guard hook** — blocks any Edit/Write to frozen `tests/acceptance/**` during implementation
2. **acceptance-gate hash integrity** — even out-of-band tampering is detected against the frozen manifest (tests **and SPEC** — quietly weakening the SPEC after gates passed no longer works; re-running gates doesn't help since only an approved re-freeze updates the hash), then `run.sh` is executed for real
3. **stop-hook (fail-closed)** — full-auto requires `acceptanceTests=pass` (skip is NOT accepted — `tests/acceptance/` is mandatory); plan-docs-full requires `acceptanceFreeze=pass`. Missing key = gate never ran = no completion

Spec changed legitimately? Only via user approval → `acceptance-unlock --approved-by-user --reason "<why>"` (issues a token that lets protect-files-guard admit edits to `SPEC.md` and `tests/acceptance/**`) → edit → `acceptance-freeze --approved-by-user` re-freeze, which consumes the token and updates test + SPEC hashes together. An outstanding token makes `acceptance-gate` FAIL and the stop-hook block completion, so the door cannot be left open. Pre-4.8 manifests (no frozen SPEC) skip the SPEC comparison for backward compatibility.

### Design Contract (v4.13.0 — frontend projects)

SPEC.md is the contract for **what** gets built; `docs/DESIGN.md` is the contract for **how it feels**.
Without it, every screen re-invents its colors, spacing, corners and fonts — the result is not "undesigned",
it is *consistently wrong*.

- **Planning (Phase 1)**: when `projectScope.hasFrontend=true`, doc-planning copies `templates/DESIGN.md`
  into `docs/` and treats it as a required document — product character, design principles (each must state
  what it gives up), the decision table (DD-NNN), screen-state rules, accessibility baseline, Korean typography,
  anti-goals. Structural choices (framework, state management) stay in `docs/adr/` — no second numbering system.
- **Provenance**: the same markers as SPEC. The **product-character and brand sections forbid `assumption`**
  (`user-fact` or `blocker` only) — a guessed character propagates consistently across every screen and is
  the most expensive thing to undo. Unresolved `blocker` → `[NEEDS-CLARIFICATION]` → clarification-gate.
- **Implementation (Phase 2)**: design values are treated as behavior contract, not as free implementation
  detail — a value that is not in DESIGN.md must be added there *before* it appears in code.
- **Verification**: `spec-completeness` fails MAJOR on a missing/still-template DESIGN.md and on a
  `UI States` table that no `AC-F-*` reflects (so the frozen acceptance tests can't cover happy path only).
  With the design-polish plugin installed, `design-polish-gate` records `tokenDrift` into
  `.claude-verification.json`; **new** contract violations (`newViolationCount`) demote a pass to
  `soft_fail` and fail under `--strict`, while pre-existing debt stays ratcheted so brownfield adoption
  doesn't deadlock. Two consecutive contract-violation `soft_fail`s escalate SOFT→HARD (v4.3.0 policy) —
  WCAG-driven `soft_fail`s never do, because they carry no ratchet.

### Lesson Memory Loop (기억 = 다음 실행 조건)

Memory is not storage — every lesson is written as a **condition for the next run**:

- **What gets recorded** (`.claude/acl-learnings.local.md`, `## LESSON` entries with a `다음 실행 조건:` line):
  - Error escalation reaching L3+ (root-cause analysis outcomes)
  - Stuck-pattern loop escapes — 3-strike (same failure 3× consecutive), OSCILLATION (two failure states alternating A-B-A-B), DIMINISHING_RETURNS (6 consecutive failed verifications with ≥3 distinct signatures) — each with a pattern-specific next-run condition
  - Successful completion (key decisions/warnings extracted from progress handoff before cleanup;
    v4.22.0 fixed the extraction paths — scope reductions come from `phases.phase_2.scopeReductions`
    and warnings accept a string or an array, so both stopped rendering as empty lines)
- **How it comes back**: `session-start` hook injects the most recent LESSON entries into the next session's context, so the next run starts already knowing what broke and what to do about it
- **No loops**: identical "next-run conditions" are deduplicated before append

### Decision Log (v4.20.0, hardened in v4.21.0 — 이유 없는 결정은 잘못된 결정이다)

A decision without a recorded reason gets re-decided by the next iteration, the next session, or the
next person — and the cost of reversing it lands there. v4.20.0 funnels every decision into one
append-only log so that never happens silently.

- **One source**: `.claude/acl-decisions.jsonl`, written only by `shared-gate.sh record-decision` —
  direct Edit/Write and Bash writes to the file are blocked by the same guards that protect
  `verification.json`, so the reason check cannot be bypassed by appending a line by hand.
  ADRs, provenance markers, `docs/CLARIFICATIONS.md` and `severityAdjustments` keep their own jobs
  (explain structure / mark origin / track questions / justify severity) and **mirror** into the log
  via `--source adr|provenance|clarification|severity|scope-reduction|inline`. Numbering is
  serialized by a directory spinlock that is **fail-closed since v4.22.0**: if the lock cannot be
  acquired within 5s nothing is appended and the caller is told to retry, instead of writing an
  unlocked line that could reuse a `D-NNNN`.
- **Reason required, deterministically**: `--why` must be ≥ 10 characters after stripping whitespace
  (counted in Unicode codepoints via jq, so the rule doesn't shift with locale). Below that, the
  record is refused — "필요해서" is not a reason. What the model supplies is `what` / `why` /
  `alternatives` / `reversible`; the script decides whether it counts.
- **Wired at the points where decisions actually happen**: assumption adoption and ADR creation
  (pm-planning), architecture agreements and `[NEEDS-CLARIFICATION]` resolutions (doc-planning),
  tech-stack details, data strategy and expensive-to-reverse implementation details (implementation),
  L1/L3 approach switches and L4 scope reduction (escalation), MEDIUM/LOW deferral and severity
  downgrades (review).
- **Enforced**: at promise time the stop-hook blocks completion unless (1) `handoff.lastIteration`
  matches the iteration just finished (`handoff-update` fills it from the Ralph frontmatter when
  `--iteration` is omitted, so the model never has to count), (2) the log has at least one entry for that iteration
  (`record-decision --none --why "..."` records that there were none), and (3) `assumptionReview.status`
  is set. Progress files without `decisionLog.enabled` (pre-4.20.0) get one NOTE line instead.
- **Scoped to one run (v4.21.0)**: `init` issues a `runId` (`run-<UTC>-<hex>`) into the progress file and
  every decision record carries it. The stop-hook check, `--list`, and the pre-compact / session-start
  injections all filter by the current `runId`, so a leftover `acl-decisions.jsonl` from a previous run
  can no longer satisfy this run's check; on successful completion the log is archived alongside the
  progress and event logs. Progress files without `runId` fall back to the iteration-only path.
  On the continue path the hook only appends a reminder to the next prompt — blocking there would
  stall the loop instead of advancing it.
- **Comes back**: `pre-compact` injects the last 5 decisions into the compaction summary (the "why"
  is the first thing context compression drops and the most expensive to reconstruct);
  `session-start` adds one observational line; `status` shows the 3 most recent.
- **Bounded recovery (v4.31.0)**: the session-start injection stays under 9,500 characters.
  Claude Code moves hook context over 10,000 characters to a file and shows a 2,000-character preview.
  Free text is cut by character, so Korean is never split mid-glyph. The report rules are kept whole.
  `recover` shows the last 5 of `handoff.keyDecisions` and the total count.
  Large text reaches `jq` on stdin, not as an argument. On Windows a command line over about 32 KB
  failed with "Argument list too long", and the hook then injected nothing.
  Recovery text points at `record-decision --list --last 20` and at keyed `jq` reads.
  It no longer tells the model to read the whole progress file. `handoff-update` prints three short lines.
- **Reversals link back** (v4.26.0): `record-decision --supersedes D-NNNN` records a decision that
  reverses an earlier one. The script rejects an unknown id, a `kind=none` record, and a decision that
  is already superseded (the error names the decision that is current now). `--list`, the pre-compact
  summary, and `handoff.keyDecisions` mark the old entry `[superseded by D-xxxx]`, so a compacted or
  resumed session does not pick a dead decision back up. `assumption-review` stops counting superseded
  interview decisions.
- **Back-compat**: `handoff-update --decision` still works but only **appends** to
  `handoff.keyDecisions` (it never replaced the list silently again) and prints a NOTE that
  `record-decision` is the only channel that satisfies the completion check.

### Pre-Start Assumption Review (v4.20.0)

The Step 0-0 interview minimizes interruption by deciding safe assumptions itself. v4.20.0 keeps that
but adds one checkpoint before work starts: pm-planning **Step 0-0.6** shows every adopted assumption
in a single table (item / adopted value / rationale / reversibility) and takes **one** AskUserQuestion —
approve all, or edit individual items. Approved items are promoted from `assumption` to `user-fact`
and each is recorded in the decision log. Zero assumptions means no question is asked at all
(`--status none`); a non-interactive run records `escalated` and lets the downstream provenance and
clarification gates do the blocking. `assumption-review` writes the result and the stop-hook requires
it in full-auto and plan-docs-full — a missing key means the step was skipped entirely.
Since v4.21.0 `--count` is not self-reported: with `--status confirmed` the gate counts this run's
`record-decision --scope interview` entries and rejects (exit 1, printing the measured number) when
they disagree — writing a number without showing the table no longer passes.
Assumptions that appear later, while writing Phase 1 docs, are folded into the clarification
batch-ask rather than becoming a second round-trip. Since v4.29.0 that batch-ask runs at Step 1-6.5,
before the smoke scripts and the acceptance-test freeze, so an answer that changes SPEC does not force
the frozen tests to be rebuilt. The architecture review agent runs in the background while the user answers.

### Planning Review Rules (v4.29.0)

Phase 1 doc review grades findings by impact. High means a failure in normal operation that does not
recover on its own: data loss, double application, a stuck state, an auth breach, a cost or money error,
or a cross-doc contract mismatch. Missing detail alone is Medium. Only Critical/High trigger another round.
A written bound that states the behavior and how it is logged is a complete spec, not a "later" deferral.
Fixes edit only the flagged section; a whole-doc rewrite needs a recorded design decision and gets a full
review. Delegated fixers get the findings and their sections, edit in place, and log each fix; a fixer
whose log and diff stop changing is replaced. Re-review rounds check each prior finding, new defects from
the fix, contract drift with other docs, and new Critical/High anywhere in the doc. Step 1-6 compares the
columns and keys of every table that appears in more than one doc, and checks that every foreign key
points at a primary or unique key; `doc-consistency` does not look at columns.

### Feature-Unit Planning (v4.31.0)

New `/full-auto` runs set `planningMode: "feature"`. Phase 1 writes the PRD, the frozen acceptance tests,
a short SPEC and the shared docs, and fixes only the feature list and its order. Each feature doc is
written in Phase 2 right before that feature is built, committed, and frozen with
`feature-spec-freeze --file docs/features/<feature>.md` (250-line cap, clean tree required).
protect-files-guard blocks edits to a frozen feature doc, and `acceptance-gate` fails when a frozen doc
changed or a completed feature has no frozen doc. The mode is copied into the acceptance manifest at
freeze time, and the gate checks feature docs when either the manifest or the progress file says
`feature`. An unapproved re-freeze keeps the old entries of changed or deleted feature docs. Doc review in this mode reports Critical/High only and stops after 2 rounds.
Runs without `planningMode`, `--start-phase 2+` on a fresh run, and standalone commands keep the
whole-docs flow. This flow has not yet been timed on a real project.

### Fail-Closed Hardening (v4.22.0)

A gate that gives up quietly is worse than no gate — it produces evidence of a check that never ran.
v4.22.0 closes the four places where this framework still failed *open*:

- **`record-decision` lock**: the `D-NNNN` numbering spinlock waited 5s and then appended **without**
  the lock, so two concurrent recorders could mint the same id. It now fails closed — nothing is
  written, the caller is told to retry, and a lock left by a dead process is still auto-reclaimed
  after 30s via its `owner` metadata. Since v4.26.1 the 5s wait is measured in elapsed seconds and
  derived from the 30s stale threshold. It used to count 50 sleep ticks, which stretched past 30s on a
  loaded single core and let a waiter reclaim a lock that had just been taken.
- **stop-hook without `jq`**: a missing `jq` used to `approve` the stop, i.e. complete the run with
  zero verification. It now **blocks** with install instructions when a Ralph loop is active;
  `ACL_ALLOW_NO_JQ=1` is the explicit, event-logged escape hatch. Sessions with no active loop are
  untouched (blocking there could never be satisfied).
- **Review round budget**: rounds are counted only after the review evidence and the source
  fingerprint check out, so a failed gate call no longer burns a round; unknown options are rejected
  rather than swallowed by a catch-all `shift`.
- **`code_review_pass` in implement workflows**: the DoD key was model-settable with no gate behind
  it. The stop-hook now requires `codeReviewFindings=pass` in `.claude-verification.json`, and the
  implement command instructs the gate as the sole recorder of that key.

Two extraction bugs are fixed alongside: the completion **LESSON** now reads scope reductions from
`phases.phase_2.scopeReductions` (objects, rendered as `feature → reduced (reason) [ticket]`) and
warnings as a string or array — previously both silently produced empty lines — and `session-start`
picks the run id from the **most recently updated** progress file instead of the first glob match.

### Portable Report-Writing Rules (v4.23.0)

Reports that pack a dozen changes into one sentence are unreadable, and a rule that lives only in
one machine's `~/.claude/CLAUDE.md` does not travel. `rules/report-writing-rules.md` is the single
source for the report format (conclusion first, a change table, a numbers table, what is left) and
seven hard rules (one idea per sentence, expand a term on first use, no `file:line` or option names
in prose, numbers go in tables, no clauses chained by dashes or arrows). The `session-start` hook
injects the file verbatim on every session start — fresh, resume, clear, and compact — on any
machine where the plugin is enabled, so the same format applies to progress reports, handoff
summaries, and commit-message bodies without per-machine setup. Edit the rules only in that file.

v4.28.0 widens the same file to all prose the plugin writes. Planning docs, README, CHANGELOG,
commit messages, and PR bodies get the sentence rules and a new list of AI writing habits. The list
comes from counting this plugin's own commits, CHANGELOG, and session reports against two
references, `blader/humanizer` and `epoko77-ai/im-not-ai`. A rewrite keeps every number, name,
command, and path, and never turns "not verified" into a claim. The adopted and rejected items are
in `docs/benchmarks/humanizer-im-not-ai.md`. The rules are guidance only. No lint blocks a commit.

### Context-Usage Reminder + Statusline Bridge (v4.24.0)

The old compaction trigger was a turn count ("12 turns in one phase → `/compact`"), which the
model had to count by hand and which said nothing about how full the window actually was. The
stop-hook now measures it: every iteration it reads the last assistant message's `usage`
(input + cache_read + cache_creation ≈ current context occupancy) from the transcript, divides it
by the window size, and logs a `context.usage` event (`usedTokens`, `window`, `windowSource`,
`pct`, `threshold`, `reminder`). At or above the threshold (`ACL_COMPACT_THRESHOLD_PCT`,
default 60) it appends a **non-blocking** reminder to the next prompt: finish the current logical
unit, run `handoff-update` + `record-decision` now, do not start a large step, and tell the user to
run `/compact`. The model cannot invoke `/compact` itself — compaction happens by user command or
by Claude Code's auto-compaction — so the reminder's job is to make sure the handoff is fresh
before the summary is taken.

Hooks never receive the window size (200K vs 1M): only the `statusLine` command's JSON carries
`context_window.context_window_size`. `hooks/statusline-bridge.sh` closes that gap — registered
as the status line, it writes `~/.claude/acl-context/<session_id>.json` on every refresh and then
either chains to your previous status-line command (preserved in `chain.json`, same JSON on stdin)
or prints a minimal `[model] ctx 13% / 1000K` line. Denominator precedence in the stop-hook:
bridge file → `ACL_CONTEXT_WINDOW` → 200000. Without the bridge a 1M session is scored against
200K and reminds early — a deliberate fail-safe, and the reminder itself tells you how to fix it.

```bash
# print the settings.json snippet
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh statusline-setup
# install + merge (backs up settings.json, preserves an existing statusLine command)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh statusline-setup --apply
# undo (restores the previous command)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh statusline-setup --remove
```

`--apply` does not point `settings.json` at the plugin directory: marketplace installs live under
`plugins/cache/<marketplace>/<plugin>/<version>/`, and the path changes on every update. It installs
a small launcher into `~/.claude/acl-context/bin/` (`run-hook.cmd` + `statusline-launch.sh` + a
bridge copy) that picks the highest cached plugin version at each call and falls back to the copy,
so the status line survives plugin updates and even removal. Takes effect on the next session.
Re-running `--apply` replaces the copies via temp + rename (never in place, the status line may be
running them); `--remove` deletes only the files it installed and refuses to touch a `bin/` that has
no `source.json`. On Windows the preserved command is also written as `chain.cmd` and the bridge
runs it through `cmd.exe` (the shell Claude Code uses for status lines), so backslash paths and cmd
built-ins survive; when the chained command fails, the fallback line ends with `(chain failed)`
instead of hiding the misconfiguration.

### Context-Fill Observation + Scoped Readers (v4.25.0)

The usage meter above says *how full* the context is; it does not say *what filled it*. In practice the
filler is the model itself: reading an in-progress SPEC or a test log whole, then reading it again after
`/compact`. v4.25.0 adds two things — measurement first, then a cheaper default path — and deliberately
**does not block**: blocking a read saves no tokens (the file gets read in two halves) and only adds turns.

- **Observation hooks (non-blocking, ACL projects only)**: a `PreToolUse:Read` hook (`read-guard.sh`) and
  check 7 of the Bash dispatcher record `context.read.large` when a file over `ACL_LARGE_READ_LINES`
  (default 300) lines is read without `limit` / `cat`-ed without a pipe filter, and `context.run.uncapped`
  when a test runner (`npm test`, `pytest`, `go test`, `bats`, …) runs outside the gates with no cap. Each
  event carries file, lines, bytes and iteration; the hook also returns an `additionalContext` hint naming
  the cheaper path (whether Claude Code surfaces PreToolUse `additionalContext` is version-dependent — the
  event log is the reliable channel). `session-start.sh` aggregates 3+ occurrences into the cross-run
  warning. Both hooks exit silently unless a Ralph-loop or progress file exists, so other projects get no
  `.claude/acl-events.jsonl`.
- **`doc-section`**: prints only the section(s) of a Markdown document whose heading matches a query
  (US-ID, title substring; falls back to a body search in `grep -C` format), with line-number prefixes,
  capped at `--max-lines`; `--list` prints the heading map. Default file is the SPEC. The implementation
  skill now uses it for per-document context reload and AC mapping instead of reading SPEC whole.
  Since v4.26.1 the body search is a case-insensitive fixed-string match in awk, so it works in any
  locale. Git for Windows' grep 3.0 aborts on `-i -F` under C or an empty locale, and the old fallback
  reported that crash as "no match". A failed search now exits 2 with an error instead.
- **`run-capped -- <cmd>`**: runs a command with the full output written to `.claude/acl-logs/` (self
  `.gitignore`d, retention `--keep 20`); the context receives only the exit code, failure-pattern lines and
  the last `--tail` lines. Returns the command's exit code. A single argument is run as a shell string
  (`bash -c`); two or more are executed as-is with quoting and globs preserved. Used for single-US acceptance runs.

Steps 3 and 4 of the original plan (delegating bulk reads to subagents; blocking `cat` of state JSON that
`status` already covers) are deferred until the event data from real runs shows they are needed.

### Subagent Kickoff Rules + Scoped Build Ladder (v4.27.0)

Subagents do not read the session's rule files, and nothing in the docs says `SessionStart` context
reaches them. v4.26.0 relied on the orchestrator copying three kickoff rules into every prompt.

- **`SubagentStart` hook** (`hooks/subagent-start.sh`): in ACL projects only (a Ralph-loop or progress
  file exists), it injects `rules/subagent-briefing.md` as `additionalContext` — the brief is the whole bar,
  no questions to the user, evidence is command + exit code + output, and say what could not be checked.
  The prompt's own output format wins. It does not inject the report-writing rules, never reads stdin,
  never blocks, and exits 0 on every path. A bats test keeps the three rule titles identical to
  `shared-rules.md`. A canary run on Claude Code 2.1.332 confirmed that the injected text reaches the
  subagent model (general-purpose and plugin-defined agents) and not the parent, and that nothing is
  injected without a progress file. Orchestrators no longer copy the three rules into prompts in ACL
  projects, but still write the done-criteria and output format. Team-mode teammates and sessions whose
  working directory moved off the project root are untested (`TODO.md`).
- **Review template**: when a change alters a function's arguments, return value, data fields or behavior,
  the reviewer also opens the code that uses it and its tests, even if those files are not in the diff. From round 2 on, a caller that
  this diff breaks counts as part of the change, not as an old defect.
- **Performance checks**: three new questions. Do several servers or processes each keep their own copy of
  state that should agree, such as sessions or rate-limit counters? Is one-time setup repeated on every
  request or in every process? Can a map, queue or cache grow without a size limit? Load comes from the SPEC. When the SPEC is silent, the
  reviewer writes down the size it assumed.
- **`NOT_CHECKED:` line**: optional. It keeps "found nothing" apart from "could not look". With zero
  findings the reviewer writes `NOT_CHECKED` and `FINDING_COUNT: 0`, which the teams completion gate accepts.
- **Implementation Step 2-1.5**: before editing, write down every caller, test, test data file, config and
  export the change touches. New code comes last. First ask whether the feature is outside the SPEC and not
  needed now, then whether the project already has it, then the standard library or what the browser, OS
  or database already provides, then an installed library. Code is never shortened by dropping input checks on outside values, error handling that protects
  data, security, accessibility or anything the SPEC asks for. A bug is fixed where it starts. Moved code
  keeps its checks.
- **`shortcut:` comments**: code that is simple on purpose says how far it holds and when to replace it.
  Reviewers treat it as a decision while the SPEC's load stays inside that limit.

Items considered and left out, with the reason, are in
[`docs/notes/v4.27.0.md`](docs/notes/v4.27.0.md).

### Quality Gates

The 54 distinct `shared-gate.sh` subcommands (plus the `update-phase` back-compat alias and `help`) include the following user-facing gates (see "Gate Enforcement Tiers" below for what actually blocks):

| Gate | Type | Catches |
|------|------|---------|
| `quality-gate` | HARD | Build/typecheck/lint/test failures (auto-records DoD `build_pass`/`test_pass`) |
| `runtime-gate` | HARD | One server boot → runs smoke-check + integration-smoke + functional-flow together (Phase 4) |
| `smoke-check` | HARD | Server startup failures (`soft_fail` = failure; server is "up" if it answers HTTP at all — 404 counts) |
| `acceptance-freeze` | HARD | Missing/unrunnable acceptance tests at planning exit (plan-docs-full); freezes SPEC hash alongside |
| `acceptance-gate` | HARD | Tampered or red acceptance tests, or SPEC modified after freeze (full-auto; skip = fail) |
| `live-testing-gate` | HARD | Open LIVE-CRITICAL/HIGH findings from real-app testing |
| `layer-coverage` | HARD | Declared frontend/backend layers missing on filesystem |
| `code-review-findings` | HARD | Open CRITICAL/HIGH review findings; review never performed; code changed after the last review round (sourceHash mismatch); counts review rounds (`--round-kind fix` → `reviewRounds.withFixes`, cap 5 → demands `record-error --type REVIEW_ROUND_CAP --level L2`; the declared kind is cross-checked against the source fingerprint — `verify`/`rerecord` after the source changed is counted as `fix`, the declaration kept in `declaredKind`). Since v4.22.0 the round budget is charged **only for rounds that actually happened** — "no review evidence" and stale-fingerprint re-runs leave `withFixes` untouched — and an unknown option (e.g. `--round-knid`) is rejected instead of silently falling back to `verify` |
| `spec-completeness` | HARD | Missing SPEC sections, TBDs in core sections, 4-dimension clarity (Goal/Constraints/SC/Context), missing/unwritten `docs/DESIGN.md` on frontend projects, UI States table not reflected in any `AC-F-*` (auto-records plan-template DoD keys) |
| `provenance-gate` | HARD | SPEC core sections without provenance markers (user-fact/repo-fact/assumption/blocker); assumptions in unsafe domains (credentials/payments/prod deploy/destructive data/PII); unresolved blockers |
| `clarification-gate` | HARD | `[NEEDS-CLARIFICATION]` tags left in docs |
| `review-escalation-check` | HARD | Risk-triggered runs (L2+ escalation / scope reduction / acceptance re-freeze) finishing without an extra escalated review round (dual/roundtable) |
| `doc-completeness` | HARD | API blocks below quantitative thresholds |
| `spec-to-tests` | HARD | SPEC endpoints without smoke coverage (plan-docs-full) |
| `definition-conflict` | SOFT | Non-Goals violations (each match must be adjudicated + recorded) |
| `doc-consistency` | WARN | Model/endpoint/naming drift across docs |
| `secret-scan` | HARD | Leaked credentials |
| `vuln-scan` | SOFT | Dependency vulnerabilities |
| `placeholder-check` | HARD | TODO/FIXME left in code |
| `external-service-check` | HARD | Missing SDK/config for declared services |
| `service-test-check` | HARD | No backend tests (full-auto) |
| `e2e-gate` | HARD | E2E test failures (auto-records DoD `e2e_pass`) |
| `implementation-depth` | SOFT* | Stub functions, empty bodies |
| `test-quality` | SOFT* | Empty/skipped tests, low assertion coverage |
| `page-render-check` | SOFT | Blank pages, console errors (non-strict records `soft_fail`, never blocks) |
| `artifact-check` | SOFT | Missing build artifact (`soft_fail`, never blocks) |
| `design-polish-gate` | SOFT* | WCAG accessibility violations; **new** design-token contract violations (`tokenDrift.newViolationCount` — pre-existing debt is ratcheted, only new drift moves the gate; `--strict` fails on either) |

\* `implementation-depth` and `test-quality` **auto-escalate SOFT→HARD after 2 consecutive fails/warns** (exit 1 until a pass; the "no tests" warn of test-quality is exempt from escalation). `design-polish-gate` escalates the same way but **only for contract-violation soft_fails** — WCAG-driven soft_fails are never escalated, since they have no ratchet and would deadlock a codebase carrying legacy a11y debt.

### Gate Enforcement Tiers

| Tier | Enforced by | Effect on failure |
|------|-------------|-------------------|
| **훅 강제 (하드)** | stop-hook (fail-closed) + protect-files-guard | Completion (promise) impossible until fixed; frozen files can't be edited. Workflow-scoped keys: `specToTests`/`acceptanceFreeze` (plan-docs-full only), `docCodeCheck`/`serviceTestCheck`/`acceptanceTests` (full-auto only), `codeReviewFindings` (implement workflows, v4.22.0 — `dod.code_review_pass` alone no longer completes) |
| **게이트 기록 (전이 차단)** | `shared-gate.sh` subcommands | Step/Phase transition blocked; results written to `.claude-verification.json` by the script only (model must never write it directly) |
| **자문 (SOFT)** | Warnings only | Proceed allowed; fix recommended. Only `implementation-depth`/`test-quality` escalate to HARD on repeat failure |

No override can bypass the 훅-강제 tier.

**Escape hatch**: to stop the Ralph Loop manually, delete `.claude/ralph-loop.local.md` — the stop-hook stops re-launching iterations immediately.

### Core Mechanisms

**Ralph Loop**: Stop Hook blocks session exit until all conditions met. Prevents false completion. `init-ralph` defaults to **max_iterations: 30** (runaway-loop protection). On non-plugin projects (no plugin progress files), the hooks stay out of the way.

**Gate History**: Every gate execution recorded. 3 consecutive same-gate failures trigger a recorded escape (with a LESSON entry) instead of an infinite loop.

**Error Escalation (L0-L5)**: Immediate fix → different method → codex analysis + roundtable → different approach → **TOO_BIG doc split (exit 4)** → scope reduction → user intervention. L3+ escalations feed the lesson ledger.

**TOO_BIG Document Split**: when L3 budget is exhausted on a single in-progress document, `record-error` returns exit 4 instead of dropping to L4 scope reduction — the doc is split into 2–5 child docs (`doc-split record`, depth-1 bound, AC union preserved) and implementation restarts at L1. The split is gated by a `pendingSplit` precondition so the model cannot self-reset the escalation ladder.

**Spec Provenance Contract**: every SPEC core section carries an origin marker (`user-fact` / `repo-fact:<path>` / `assumption: <rationale>` / `blocker`). Unsafe domains (credentials, payments, prod deploy authority, destructive data ops, PII) can never be assumptions. Blockers convert to `[NEEDS-CLARIFICATION]` batch questions. Adopted from ouroboros's interview convergence contract, enforced deterministically by `provenance-gate`.

**Trigger-Based Review Escalation**: normal runs use the user-selected review mode; runs that hit risk triggers (L2+ escalation, scope reduction, acceptance re-freeze) must add one escalated review round (2nd codex pass if available, else the roundtable agent) with deterministic evidence, or the stop-hook blocks completion.

**Review Source-Hash Binding** (v4.9.0, from gajae-code's frozen sourceHash cohort): every review round captures `shared-gate.sh source-hash` (HEAD + dirty-state fingerprint, `.claude*` excluded) and records it as `roundResults.sourceHash`. `code-review-findings` compares the last round's hash to the current state — reviewing then quietly editing code can no longer complete (the freeze trilogy: acceptance tests + SPEC + reviewed-code binding). Parallel reviewers (solo 3-way, dual 2×codex) are pinned to one captured hash. Non-git projects skip gracefully.

**Review Ratchet (round 2+)**: five convergence rules keep repeated rounds from diverging — delta-only scope (diff since last reviewed hash + open findings), novelty justification for new findings on unchanged code, verdict monotonicity (no re-opening without new evidence), severity scoping (no inflation on re-report), and counter-review (dual's 2nd call audits the 1st call's scope inflation). Prompt-layer rules in review-perspectives.md; they never weaken the 0-finding recording obligation.

**Upfront Ambiguity Gate** (v4.10.0, from ouroboros/gajae deep-interview): before writing any planning doc, Phase 0 scores requirement clarity across 4 weighted dimensions — Goal (.30) / SuccessCriteria (.25) / Constraints (.25) / Context (.20). The AI supplies the scores; `ambiguity-score` computes the weighted composite and decides deterministically — pass needs composite ≥ 0.8 **and** every dimension ≥ 0.6 (a floor that stops one clear dimension from masking a blank one). Below threshold, the interview loops on the weakest dimension. Intervention-minimizing order (user attention > model tokens): `repo-fact` gaps are auto-resolved by forked subagents (never asked), safe assumptions auto-filled, and only genuine `user-fact`/`blocker` items go to a single batch AskUserQuestion. A max-rounds cap (3) prevents infinite interviews — residual ambiguity converts to `[NEEDS-CLARIFICATION]` for the downstream fail-closed gates. Scoring is AI, arithmetic/verdict/recording is script; false high scores are caught later when `spec-completeness` re-checks the same 4 axes from the files.

**Practices from pstack** (v4.26.0, from `backnotprop/pstack` v0.15.48): CRITICAL/HIGH review findings carry run evidence (command + output) and findings with one root cause are merged before fixing; before raising an error level, failed attempts are reverted file-by-file and the premise shared by the failed fixes is written down and tested (a wrong premise allows one same-level restart, observable via the `reset` field on `error.recorded`); `--supersedes` links reversed decisions; acceptance tests assert user-visible behavior, not internals; subagent prompts carry three kickoff rules (the brief is the whole bar, no questions to the user, evidence = command + exit code + output); handoff reading has explicit trust levels (decisions are followed, gate results are rerun); CONTRIBUTING has a ladder for adding new checks. Everything not adopted, with the reason, is in [`docs/benchmarks/pstack.md`](docs/benchmarks/pstack.md).

**Event Log**: append-only `.claude/acl-events.jsonl` (gate results, errors, escalations, loop exits, splits, re-freezes — dot-notation event types, capped, archived on success). Observability only — no gate reads it, so it can't be gamed.

**IMPL Code Review**: Reviews code against SPEC.md (STUB/SCHEMA/MISSING/HARDCODE/FLOW).

**DoD 기록 주체 원칙**: every DoD key is either auto-recorded by its owning gate (e.g., plan template's 5 keys ← spec-completeness/definition-conflict, `code_review_pass` ← code-review-findings, `live_testing` ← live-testing-gate) or has an explicit documented jq instruction — the model never invents `checked: true`.

## License

MIT. See [LICENSE](LICENSE).
