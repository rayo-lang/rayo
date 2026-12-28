---
name: implement-spec
description: "Implement the result of /to-spec and /to-tickets in code."
disable-model-invocation: true
---

You have been provided a spec. This spec should have tickets associated with it, describing how to implement the spec.

The issue tracker should have been provided to you. If not, tell the user to run `/setup-matt-pocock-skills`.

The goal is the entire spec implemented as a **stack** of pull requests, with every ticket resolved the way the issue tracker closes work. `docs/agents/pull-requests.md` says how large each pull request may be, and how a stack is kept.

The tickets are not a list of steps. They are a **task graph** with blocking relationships between them. This means there is always a **frontier** of tickets which are ready to be grabbed.

Communication to and from subagents should be sparse. Communicate primarily through **context pointers**: to the spec, tickets, research notes, and previous commits. Don't duplicate information already available via pointers.

**Implementer subagents** should be run in the background where possible for maximum concurrency.

## Steps

1. Read the spec and tickets to understand the task graph.

2. (optional) Use an **exploration subagent** to conduct any exploration required by the tickets - relevant codebase files or external documentation. Ensure the exploration subagent can save files - it should save its markdown notes in a directory outside the repo, accessible by all future subagents. This lets **implementer subagents** focus on implementation rather than exploration.

3. Start from the main branch. The **top of the stack** is the last branch added in step 5 whose pull request hasn't merged, or the main branch, brought up to date, where there is none.

4. Use **implementer subagents** to implement each ticket, each in its own worktree on its own branch. Each implementer subagent:
   - confirms its worktree is based on the top of the stack before starting, and resets onto it if not;
   - calls the Skill tool with `tdd` to build the ticket;
   - splits its work into several branches, each on the one before, where it is larger than one pull request may be;
   - detaches its worktree (`git switch --detach`) once its branches are finished, since git rebases no branch that a worktree holds

5. Once an **implementer subagent** completes, rebase its branches onto the top of the stack with a **merger subagent**, one implementer's at a time. The rebase takes only the commits of their own, since what they were built on may have merged since: `git rebase --update-refs --onto <top of the stack> <the commit they were built on>`, run on the last of them. Start a new stack where none of the last one is left open. Open a draft pull request for each branch, the last of which closes the ticket. The pull request that finishes the last ticket closes the spec too.

6. If this changes the **frontier** of available tickets, kick off more **implementer subagents** to work on the new tickets. This allows for maximum concurrency.

7. Have a fresh agent review each pull request once it opens, as `docs/agents/pull-requests.md` says. The **implementer subagent** that built it fixes the findings: it checks out the branch as it now stands, commits, and detaches its worktree again. Rebase the branches above it, and send each round of fixes back to the same reviewer until it approves. Mark each pull request ready once it and those below it are approved, and merge them from the bottom up while the others go on, as that page says.

8. Report the stack, and what is still unchecked after the reviews.

9. Clean up all **implementer subagent** worktrees.
