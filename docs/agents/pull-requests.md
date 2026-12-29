# Branches, commits and pull requests

How a change reaches `main` on `rayo-lang/rayo`: the branch it is made on, its commits, the pull request that carries it, its review, and its merge. Issues are in `issue-tracker.md`.

## Branches

**Commit on a branch named `impl-<feature-slug>`**; when an AI model does the work, append `-via-<model>-<version>`, slugged the same way (`impl-arena-reset`, `impl-arena-reset-via-opus-5-5`). Never commit to `main`.

## Commits

**Every commit you write and every pull request title has the Conventional Commits subject `type(scope): summary`**, the summary starting with a lowercase imperative verb (`feat(sema): check calls to user functions`). Aim for a commit subject under 72 characters, and a pull request title under 65, so that with the ` (#N)` its merge commit adds, `git log --oneline` and GitHub show each whole; a reviewer treats the length as advice, never a finding.

- **Type:** `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore` or `revert`.
- **Scope:** the one module whose behaviour changes, not counting tests (`syntax`, `sema`, `driver`), or a docs area such as `spec`, `guide`, `adr` or `agents`; left out when the change spans several.
- **Breaking change:** one that rejects a program `rayoc` accepted, changes what such a program does, or breaks a `rayo` or `rayoc` command line that worked, puts `!` before the colon (`feat(driver)!: drop 'rayo check'`).
- **A merge of a branch's base into it** keeps the subject git gives it, since the squash merge leaves that subject out of `main`.

## Opening a pull request

**Each pull request is one change that a reviewer can judge, and `main` can take, on its own.** A part of a change that could be judged and taken without the rest is a pull request of its own, stacked on the one it builds on ([below](#stacked-pull-requests)).

**A pull request changes at most 1,000 lines**, with the lines it adds and those it removes counted together, tests and docs included. A larger change is split into a [stack](#stacked-pull-requests). Where `main` can't take a feature that is only partly built, the compiler goes on refusing the feature until the last pull request of its stack turns it on. A step over the limit that can't be split with its tests still passing, such as one that changes the text of many snapshots, goes in a pull request of its own, with nothing else in it. Before it opens, ask the user whether it may pass the limit, and say in its description that it does and why.

**Pull requests follow the `create-pr` skill.**

**A pull request is a draft until its review approves**, through every round, since CI runs only on one that is ready for review, and a run on a change that is still moving is wasted. In a stack, it stays a draft until those below it are approved too, since a fix to one of them gives every pull request above it a new head. Then `gh pr ready <N> -R rayo-lang/rayo` marks it ready.

**Before you push a change that needs a [round](#reviewing)** to one that is ready, turn it and those above it in its stack back into drafts, each with `gh pr ready <N> -R rayo-lang/rayo --undo`.

## Stacked pull requests

A change that builds on an open pull request is **stacked** on it: its base is the branch below it, and the stack's branches are kept with `gh stack` (`gh extension install github/gh-stack`), so that a change in one reaches every branch above it. `gh stack <command> --help` says what each command does; this is what it doesn't:

- **Start:** `gh stack init <branch> …`, bottom to top, adopts the branches, and `gh stack add <branch>` starts the next. Each pull request opens as `create-pr` says, and `gh stack link <pr> <pr> …` then links them. `gh stack submit` would open them with generated titles and bodies, not create-pr's.
- **Change:** after a commit to one branch, `gh stack rebase --no-trunk` rebases the branches above it without moving the stack onto a newer `main`, and `gh stack push` pushes them. Where you can't force-push, merge each branch's base into it instead, from the branch above the changed one up, and push them normally.
- **Merge:** the stack merges from the bottom up as its pull requests are approved, as [Merging](#merging) says. After a partial merge, GitHub retargets the next onto `main` and rebases the rest, and `gh stack sync` brings the local branches level and pushes them. Where it stops on a conflict, `gh stack rebase` and `gh stack push` finish the job; `gh stack sync --help` lists the other ways it stops.
- **Rebase rounds:** note each pull request's head and base before part of the stack merges, and before `rebase` or `sync` rewrites them, then take the new ones from GitHub once the branches are pushed, to tell whether each rebase changed a commit and so is a review round ([below](#reviewing)).

## Reviewing

**A review looks for any reason the change shouldn't land on `main`.** A fresh agent, apart from the author, reviews each pull request, so its reading isn't anchored on the author's account.

- **Its prompt** gives the pull request's number, its head and its base, and nothing more. The reviewer checks the head out in a worktree of its own and compares it with the base. No one answers its questions.
- **It decides what to examine.** It reads the change and the code around it, works out what could go wrong with this change in particular, and tests each of those, running the code where reading can't settle it. The pull request's description, its linked issues, the spec and the project's rules say what was intended, and the change has to meet them, but a problem that none of them mentions counts as much. No list says which kinds of problem to look for, since whatever a list left out would go unchecked.
- **It reports each finding** with its file, line and fix, and what happens if it lands as it is, which ranks it:
  - **blocking:** the change does harm, or fails at its purpose;
  - **should-fix:** it breaks a rule of the project, or leaves a problem that costs more to fix later;
  - **nit:** the change is fine without it.
- **It then says what it examined, how, and what it couldn't check**, so a gap in the review shows. Once the review approves, the author checks what it can of the rest, and reports what is still unchecked to whoever gave it the work.
- **Each round of fixes** goes back to that agent, continued with `SendMessage`, with the new head, its new base where a clean rebase or merge has moved it since the last round, and two lists: what the author fixed, and what the author didn't fix and why. That message is all the reviewer gets: never what to conclude, what would approve, or more argument for a reason. The reviewer reviews every commit since the head it last reviewed, comparing across such a rebase with `git range-diff` as a rebase round does, and judges each fix and each reason for itself. A change to the pull request's title or body alone is a round too, with the head unchanged.
- **A clean rebase needs no review**, whether onto a newer base or after the pull request below it in a stack merges: where `git range-diff <old-base>..<old-head> <new-base>..<new-head>` marks every commit `=`, the pull request's own diff is unchanged, and CI and the [Mac run](#merging) passing on the new head are all it needs. Its approval carries over to the new head.
- **A rebase that changes a commit**, as resolving a conflict does, is a round of its own. It goes to the same reviewer with the new head and base, and lists what the rebase changed; the reviewer compares the two with `git range-diff <old-base>..<old-head> <new-base>..<new-head>`. A merge of the branch's base into it, `main` or the branch below it in a stack, in place of a rebase, follows the same rule, with `--remerge-diff` added to the same command: where the commits match and the merge commit shows nothing, it merged clean and needs no round; where the merge commit shows what resolving a conflict changed, it is a round, and the reviewer checks that the pull request's own diff is otherwise unchanged.
- **A review approves** when none of its blocking or should-fix findings holds. A decline the reviewer rejects is fixed, or goes to the user to decide, and is never argued again. A finding the user decides against no longer counts.

## Merging

**A pull request merges as one squashed commit, once CI and the Mac run pass on the head its reviewer approved.** CI's macOS job is turned off, so the Mac run does its work. The author, or whoever merges the pull request, makes it on a Mac, with that exact head pushed and checked out in a worktree with no local change:

```sh
python3 scripts/mac_run.py
```

- **What it runs** is what CI's job would: the tests the change reaches, and the install where the change touches a path the install reads. A change that needs neither, such as one to the docs, passes at once.
- **Its result is the head's `mac` status on GitHub**, which says what ran. A pull request merges only where that status passes, and a new head has none until it gets a run of its own. In a stack, each pull request that merges needs one, on its own head.
- **It tests a checkout of its own**, in the worktree's `.build/mac-run`, so work in the worktree can go on. The next run in the same worktree starts from that build. It refuses to start while another run is under way there.

As soon as the review approves, the Mac run passes, and the author has checked what it can of what the reviewer couldn't, turn on auto-merge for that head, so GitHub merges it when CI passes and no one waits on CI:

```sh
gh pr merge <N> -R rayo-lang/rayo --auto --squash --match-head-commit <approved head> \
  --subject "<pull request title> (#<N>)" --body-file <message file>
```

- **The message file** is a plain paragraph, wrapped at 72 columns, that says what the change does, written from the diff as the pull request body is, with no section headings and no attribution.
- **If GitHub refuses auto-merge because the pull request can already merge**, run the same command without `--auto`: it merges at once.
- **Before you push to a pull request whose auto-merge is on, or edit its title or body**, turn it off with `gh pr merge <N> -R rayo-lang/rayo --disable-auto`, so nothing the next round hasn't approved can merge, whether a new head or the old subject and message. Turn it on again, with the subject and message that round's head and title call for, once that round approves, or, after a clean rebase or merge, once the Mac run passes on the new head, whose approval carries over ([above](#reviewing)).
- **Once `main` moves ahead of a pull request based on it, rebase it onto `main`**, since `main` takes only a branch that is up to date with it; CI and the Mac run go again on the new head, and the rebase is a review round only where it changes a commit ([above](#reviewing)). Where you can't force-push, merge `main` into the branch and push it normally instead: the squash merge gives `main` the same result as a rebase. The bottom of a stack moves only with the branches above it, through `gh stack rebase` and `gh stack push`, or, where you can't force-push, by merging each branch's base into it from the bottom up, a round for each pull request the move changes ([above](#reviewing)).
- **A stack merges from the bottom up, as soon as its lowest pull requests are approved**, while the work on those above goes on, since what waits has to pass CI and the Mac run again each time `main` moves. Take the lowest pull request and each one above it, up to the first that isn't approved. They land together, and `main`'s rules hold for each, so CI and the Mac run have to pass on every one of their heads. Make the Mac runs one after another in one worktree, from the bottom up, so each starts from the last one's build. Wait for the runs of all of them, since merging a part rebases the rest and starts their runs again. Where one fails, merge those below it. Once what the reviewer couldn't check is checked on each as far as its author can, make sure that each head is still the one approved, since the command pins none. Then run `gh stack merge <N> --yes --squash`, with `<N>` the top one of them, since GitHub refuses `gh pr merge` and auto-merge for a stacked pull request. Each pull request lands as its own squashed commit, whose subject is its title and ` (#<N>)`, or its one commit's subject where it has only one, and whose message lists its commits; the message file doesn't apply.
- **A pull request whose CI or Mac run fails doesn't merge.** Fix the failure in a new commit, and send it to the reviewer as a round.
