# 0014: AI gateway for category suggestions

- Status: accepted
- Date: 2026-12-04

## Context

Phase 7 of the plan. The standing rules: no AI change is applied without
explicit approval (not even a small one), AI runs only when a button is
tapped, raw transactions and secrets are never logged, keys stay in secure
storage, and any new permission needs a reason shown to the user.

## Decision

- **Provider: Anthropic (Claude), model `claude-opus-5-5`**, called over
  plain HTTPS because Dart has no official SDK. The plan's provider question
  was never answered, so this is the default; `AiProvider` is an interface,
  so another adapter can be added without touching the rest. Output is
  constrained with a JSON schema, and a `refusal` or cut-off answer is an
  error, not a result.
- **Keys:** a primary and an optional backup, in the `SecretStore`. The
  backup is tried when the primary is rejected, rate limited, or the service
  is down or unreachable, not when the model refuses.
- **First feature: suggest categories** for payees that still need one. What
  is sent: payee name with any run of 4 or more digits hidden, money in or
  out, and the category names. The consent sheet lists these before the
  Send button, and the same field names are stored in `ai_requests`
  (never the content).
- **Suggestions are proposals.** One per payee, with the version of every
  transaction it covers. Approve applies it in one transaction as a manual
  category (with no "always" rule, so a rule is a separate decision). If any
  covered transaction changed, was deleted or got a category meanwhile, the
  proposal is marked stale and nothing is applied. Proposals expire after
  14 days. Answers that name a payee or category that wasn't sent are
  dropped.
- **Audit log:** each event (created, approved, rejected, expired, stale,
  applied) is appended with a SHA-256 chain over the previous entry;
  triggers already refuse UPDATE and DELETE. `auditIntact()` re-checks the
  chain.
- **Permission:** INTERNET is added, used only for taps on AI buttons. There
  is no background networking.

## Consequences

- Needs the user's own Anthropic account and a key; with no key nothing
  happens and the buttons say so.
- Each ask can cost a little (low effort, one request for up to 40 payees).
- Later AI phases (advice, goal helper, write access) reuse the provider,
  proposal and audit pieces.
