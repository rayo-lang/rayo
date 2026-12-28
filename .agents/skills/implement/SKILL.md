---
name: implement
description: "Implement an issue, spec or set of tickets end to end: build it test-first, open its pull request, and take it through review until approved. Use when handed work to implement."
---

Implement the work described by the spec, tickets or issue you were given. Branches, pull requests and reviews follow the repo's rules.

Work on a branch of your own, from the newest code the work builds on; where a branch or pull request for the work already exists, continue it. Use /tdd where possible, at pre-agreed seams.

Run typechecking regularly, single test files regularly, and the tests your change reaches once at the end.

Commit your work, and open a draft pull request.

## Review

Start a fresh reviewer agent on the pull request. Fix every finding that blocks approval, and apply the nits you judge worth it. Send each round back to the same reviewer, with what you fixed and what you declined and why, until it approves. Where your work is a stack, merge its approved pull requests from the bottom up as the repo's rules say, while the others go on through review.

## Hand back

Once the review approves, make the Mac run on the approved head, and mark the pull request ready, which starts CI. In a stack, make one run for the pull requests that are ready to merge together, on the head of the top one. Where one is stacked on another that isn't approved yet, leave it a draft with no run, and say so. Report the pull request, that head, the run's result and what is still unchecked after the review to whoever gave you the work, and stop: the merge of what hasn't merged yet is theirs. Hand back early with any decision only they can make. When they send you back, because CI failed or the pull request conflicts with or falls behind its base, fix it and take what changed through the same reviewer again. A rebase that changes no commit needs only CI and the Mac run on its new head.
