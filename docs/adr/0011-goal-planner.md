# 0011: A deterministic goal planner

- Status: accepted
- Date: 2026-12-02

## Context

Kartick shared a planning document for a "Financial Goal Intelligence
Engine": goals that say whether they're achievable from your real records,
what to save each month, how you're tracking, and what to change when you
fall behind. It recommends deterministic maths over an LLM, reusing the
existing records rather than duplicating them, and keeping investment
advice out of scope.

## Decision

- **No AI in the engine.** Profile, feasibility, allocation, progress and
  advice are pure functions in `finance_core` with fixed tests, so the same
  records give the same answer. AI help with goals stays in phases 8 to 10,
  behind approval.
- **The app is offline-first, so the engine runs on the phone**, as the
  document suggests for apps with no backend. Nothing new leaves the device.
- **Medians over six complete months**, a conservative income when it
  swings, and confidence shown with every figure. Missing income is
  "unknown", never zero.
- **Setting money aside is a virtual earmark** recorded as a ledger, never a
  transfer. Only money you assign to a goal counts towards it, never a whole
  balance, so the same money can't fund two goals.
- **Room is shared by priority**, with the total handed out never above the
  room there is, and the conflict shown when goals ask for more. Priorities
  are only ever changed by you.
- **Plans are versioned.** Creating, editing, applying a what-if, resuming
  or "Update the plan" saves a new version with its reason and assumptions;
  adding money does not.
- **Thresholds are defaults** (1.0 and 0.75, 30% budget trims) kept as
  named constants.
- **Goals replace Categories as a tab**; Categories moved to home's "More"
  menu, keeping five tabs.

## Not yet

Reminders and notifications (there is no notification service yet), saved
what-if scenarios, confidence ranges, seasonality, and recurring-payment
detection feeding commitments.
