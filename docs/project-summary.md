# ARC_FILE: docs/project-summary.md
# arc — project summary
# Created: 2026-07-27
# Updated: 2026-12-28

## Purpose

ARC is Jan Mura's general-purpose personal Bash workflow toolkit. It
provides short, screen-reader-friendly commands for clipboard handling,
command-output capture, file transfer, deployment, Git operations,
archive extraction, and Markdown conversion across macOS, Ubuntu, and an
OCI server. ARC has its own repository and workflow.

## Repository

- Remote: `git@github.com:arachnet-project/arc.git`
- Branch: `main`
- Latest verified feature commit: `63e671d` — `feat: add verified tf
  transfer between laptops and OCI`
- The commit was pushed from Ubuntu to `origin/main` on 2026-12-28. The
  MacBook was fast-forwarded to it. Both working trees were clean.

## Repository layout

The tracked project includes `aliases.sh`, `README.md`, the `docs/`
project-control and user-guidance documents, and `wrk/commit.sh`,
`wrk/pull.sh`, `wrk/repo-session-open.sh`, `wrk/tf.sh`, and
`wrk/test_tf.sh`.

`wrk/session_plan.md` is not used as a shared plan and remains ignored by
Git. The numbered next-session plan belongs in this summary; actionable
work remains in `docs/TODO.md`.

## Tools and configuration

- `aliases.sh` is sourced after `PROJECT_ROOT` is exported. On Ubuntu,
  `.bashrc` sets `PROJECT_ROOT="$HOME/project_embeddings"` and
  `ARC_ROOT="$HOME/arc"`, then sources `$ARC_ROOT/aliases.sh`.
- The same aliases file is intended for macOS and Ubuntu. macOS uses
  `pbcopy`/`pbpaste`; Linux uses `xclip`.
- The clipboard capture file and download/transformation directories live
  under `~/.cb`. `xcom` and `xpull` capture their command output there.
- `nano` is the selected editor; `EDITOR=nano` was confirmed and tested
  through `xed` on macOS.
- Ubuntu smoke tests confirmed aliases load, `xrun` captures timestamped
  output, and `xdep` is defined.
- `wrk/commit.sh` requires a commit message, supports explicit paths, and
  pushes to the configured upstream. `wrk/pull.sh` requires a clean tree
  and uses fast-forward-only pulling.
- `xtfup` and `xtfdown` run `wrk/tf.sh`, which moves `~/tf` between a laptop
  and OCI. The copy is verified by SHA-256 before the source is deleted. The
  limits and exit codes are described in `README.md`.

## Workflow and document policy

`docs/dev_workflow.md` now defines session opening and close-out. At
session opening, read the workflow, this summary, and TODO; run
`bash wrk/repo-session-open.sh --tracked-files`; review the local state;
then use `xpull` before work if the tree is clean and the state is
understood.

Rule 8 states that no machine is primary: pull before a work block and
commit/push before handing work to another machine. Close-out commits use
`xcom` and must be verified on `origin/main`.

The document metadata policy is: maintained documents carry `Created`
and `Updated` dates; stable guidance documents carry a version; frequently
changing `TODO.md` and `project-summary.md` do not. Their revisions are
recorded by Git.

This workflow governs ARC only.

## Work completed this session

1. Added `wrk/tf.sh` v1.2 with the commands `xtfup` and `xtfdown`. Claude
   prepared it from Jan's draft, and GPT reviewed it three times.
2. Added `wrk/test_tf.sh`, which tests the script against OCI without using
   the real `~/tf`. All 41 tests passed on Ubuntu and on the MacBook.
3. Completed one real transfer of disposable files from Ubuntu to OCI and
   from there to the MacBook. Six files were checked against a checksum list
   made on Ubuntu. An output file that had been saved into `~/tf` on OCI
   between the two steps was also moved, as intended.
4. Synchronized the MacBook with `origin/main`.

Decisions: the destination is refused if `~/tf` exists; only one transfer may
run at a time; there is no lock; the script always works on `~/tf`.

## Current status and unresolved history

- Ubuntu and the MacBook were clean at `63e671d` on 2026-12-28.
- The local MacBook change to `docs/dev_workflow.md` reported on 2026-11-01
  was no longer there. How it was resolved is not recorded.
- SSH from the MacBook to `ara` warns that the connection does not use a
  post-quantum key exchange. Transfers work. See `docs/TODO.md`.
- An earlier account described an Ubuntu checkout with expected files
  untracked and Git helper files deleted. Later audits showed the expected
  tracked paths on both machines. The cause of that earlier discrepancy
  is unknown; no current structural mismatch was found.
- The Ubuntu `.bashrc` `unexpected EOF` report around lines 76–77 remains
  undiagnosed.

## Known limitations

- `xtfup` and `xtfdown` cannot detect every change made to `~/tf` during a
  transfer. They do not transfer extended attributes, ACLs or macOS tags.
- On macOS `wrk/tf.sh` was tested with Bash 5.3.20. Bash 3.2, which macOS
  provides, was tested only on Linux in Claude's workspace.
- `xdep` replaces an existing destination without prompting.
- Linux clipboard commands require `xclip` and an available graphical
  clipboard session.
- Archive extraction should be limited to trusted files.
- Markdown conversion with `xmd` requires Pandoc and a suitable output
  engine for the requested format.
- The iPhone SE setup is incomplete. The ED25519 key was generated in
  Working Copy, GitHub OAuth was completed, and the public key was
  registered; the Working Copy clone test and Blink Shell/SSH setup remain.

## Next-session plan

1. Define ARC's agent supervision principles: allowed inspection, scoped
   edits and tests, review points, and commit/push authority.
2. Apply the approved metadata scheme to the remaining maintained
   documents, updating dates and adding versions only where appropriate.
3. Resume iPhone SE setup after the agent workflow work: Working Copy
   clone/test, then Blink Shell/SSH setup for Ubuntu and `ara`.
