# g10-qms: MR to dev + hotfix MR to production

Remotes: `origin` = fork `gitlab.vdx.vn/doanvh/odoo-qms`; `upstream` = `may10/odoo-qms`.
`glab` is logged in as `doanvh`. Each fix gets two MRs: one to `dev`, then a cherry-pick to
`production`. Merged examples: !1699 to dev and !1701 to production.

## Dev MR
1. The working branch (for example `mr-1684`) often carries other unmerged commits. Do not open
   the MR from it.
   - Save the fix: `git diff -- <module> > /tmp/fix.patch`, then
     `git stash push -m <name> -- <module>`.
   - Create a clean branch: `git switch -c fix/<topic> upstream/dev`.
   - Apply the fix: `git apply --3way /tmp/fix.patch`.
2. Run `py_compile`. `rg` the removed symbol, ignoring `i18n/**`; stale `.po` and `.pot` entries
   are harmless.
3. Commit with a `[FIX]: ...` message, then `git push -u origin fix/<topic>`.
4. Open the MR:
   `glab mr create -R may10/odoo-qms --head doanvh/odoo-qms --source-branch fix/<topic> --target-branch dev --title ... --description "$(cat body.md)" --remove-source-branch --yes`
   The body covers summary, root cause, changes, a before/after test table (ad-hoc, not the
   suite), and the deploy step (`-u <module>`).
5. Verify the MR through the API:
   `glab api "projects/may10%2Fodoo-qms/merge_requests/<iid>/changes"`.
   Check state, source/target branch, and the changed paths.

## Production hotfix
1. `git fetch upstream`. Confirm `upstream/production` contains the buggy code:
   `git show upstream/production:<path> | rg <symbol>`.
2. `git switch -c fix/<topic>-prod upstream/production`, then
   `git cherry-pick <dev-commit>`.
3. Push, then open the MR with `--target-branch production`.
   - Body: "cherry-pick of !<dev MR>", the cause and change in brief, and say that the test
     evidence lives on the dev MR.
   - Check `merge_status` = `can_be_merged`.
4. Report: the MR URL, the commit, the checks run on this branch (often only `py_compile`), the
   branch now checked out locally, any leftover stash, and numbered next steps (CI, merge,
   deploy `-u`, re-test as the reporting user).

## "rebase code"
1. Check every open MR first instead of rebasing blindly. Read
   `glab api projects/may10%2Fodoo-qms/merge_requests/<iid>` and look at `state`,
   `detailed_merge_status` and `has_conflicts`. Only the `need_rebase` ones need work; leave merged
   and `mergeable` MRs alone.
2. Run `git fetch upstream origin`, then `git rebase upstream/<target>` on that branch.
3. Prove the code didn't change with
   `git range-diff <old-base>..<old-sha> upstream/<target>..HEAD` (it should print an `=` line). Also
   `git show --stat` the commits pulled in; usually it is a CI bot commit `[i18n] Update POT`.
4. Push with a lease pinned to the old SHA:
   `git push --force-with-lease=<branch>:<old-sha> origin <branch>`.
5. Re-read the MR. It should show the new `sha`, and the status moves to `checking` /
   `ci_still_running`. Report that tests were not re-run locally and that CI is pending.

## "gộp mr" (ambiguous: merge vs combine)
"gộp" can mean *merge an MR* or *combine several MRs into one*. List the open MRs first
(`glab api "projects/may10%2Fodoo-qms/merge_requests?state=opened&author_username=doanvh"`, showing
iid, target, `detailed_merge_status`, pipeline), then ask with `clarify` and give numbered choices.
In this session the first "gộp mr" meant "merge !1743 once CI passes". The second, "gộp chung 3
issue vào 1 mr", meant combine.

**Merging is blocked for `doanvh`.** The account has Developer access (30), and `dev` is protected
with merge access for Maintainers only, so `glab mr merge` returns "You do not have permission to
merge this merge request". Check this before trying:
`glab api projects/may10%2Fodoo-qms/protected_branches/dev` (`merge_access_levels`).
Still poll the CI until it reaches `success` / `mergeable`. Then report the MR URL, the passing
pipeline id, and the SHA, and ask the user or a Maintainer to click Merge.

## Combining several open MRs into one ("gộp chung N issue vào 1 MR")
1. Check that none of the commits is already in `upstream/dev`
   (`git merge-base --is-ancestor <sha> upstream/dev`).
2. Create a new branch from `upstream/dev`, then `git cherry-pick` each MR's commit in order. This
   keeps one commit per issue.
3. Expected conflicts, all of them unions:
   - **`tests/__init__.py`:** keep both import lists. A regex that drops the
     `<<<<<<<`/`=======`/`>>>>>>>` markers and keeps both sides is enough.
   - **Field blocks added at the same spot in `stock_picking.py`:** keep every new field and its
     compute. **Keep only one copy of a field that both sides declare**; `total_quantity_m` was
     already in `dev`. Check with `rg -c "<field> = fields"`.

   After each step, run `py_compile`, parse the XML, and confirm no conflict markers are left.
4. Run the full module suite on the combined commit (`run_g10_tests.sh <sha> /g10_stock full`,
   83/83), then run ruff on all new test files.
5. Push and open one MR. The body has one section per issue, the combined test evidence, and the
   "not included" notes.
6. Close the old MRs, each with a note: `glab mr note <iid> -m "Superseded by !<new>"`, then
   `glab mr close <iid>`. Report the new URL and the list of closed MRs. Leave MRs that target
   another branch (production hotfixes) out of the combine.

## Running module tests locally (both bases)
Local Odoo venv is Python 3.14 and won't run Odoo 18. Use `scripts/run_g10_tests.sh <ref> <tags> [full]`.
It `git archive`s the ref into `/tmp/hermes-verify-*` and runs inside a throwaway `odoo-odoo:18`
container on the `barett-local` network/DB. It installs `unixodbc`, the pip deps and `openpyxl>=3.1.5`.
- Test against `origin/<branch>` **after** the final commit/amend/push, so the evidence matches the MR SHA.
- Prove the test bites by running it on the base first: copy the base file in with
  `git show upstream/<base>:<path> > <path>`, run, then restore. Report a before/after table.
- `full` (whole `/g10_stock`, 69 tests) needs g10_stock installed with demo **then**
  `g10_miti_synchronization` in a second `-i`. Other orders error on `id_miti`.
- **production `button_validate` does `self.env.cr.commit()` for draft pickings (dev doesn't).** Tests
  must create the picking with `move_ids` and call `action_confirm()` before validating, or they
  fail with "Cannot commit or rollback a cursor from inside a test". A picking with no moves stays
  draft after `action_confirm`.
- New tests: don't set `id_miti`/`last_edit_miti` on products. Those fields come from the miti module.
- Run `uvx ruff check <files>` **and read the result before committing**. Pre-existing UP009 in
  `tests/__init__.py` is not yours.
- Cherry-pick to production often conflicts on `tests/__init__.py`, because dev has more test
  imports. Resolve it by taking production's file plus your one import line. Don't take dev's list.
- Also check MR CI: `glab api projects/may10%2Fodoo-qms/merge_requests/<iid>` returns
  `head_pipeline.status` and `sha`.

**Container cleanup: never kill by image.** `docker ps --filter ancestor=odoo-odoo:18` also matches the
user's own long-running `odoo` and `barett-local-odoo` containers. One cleanup killed `odoo`, and it
had to be restarted and reported. Name the test container (`--name hermes-verify-run`) and kill only
that name.

**`barett-local-db` may be stopped.** After a reboot every container is `Exited (0)`, and a test
run fails at once with `container ... is not running`. Check
`docker inspect -f '{{.State.Running}}' barett-local-db`, start it, wait for `pg_isready`, and stop
it again afterwards; both scripts do this. Tell the user you started and re-stopped it.

**A run that prints nothing for 4+ minutes:** `docker exec hermes-verify-run ps aux` shows what it
is doing. Once it sat in `apt-get update` (slow mirror). Kill the process, `docker rm -f
hermes-verify-run`, drop the `hermes_verify_*` DBs, wrap the apt step in `timeout 240 sh -c "..."
|| echo APT_TIMEOUT`, and re-run from the already-exported source dir. The second run finished
normally.

**Non-`g10_stock` modules:** `MODULE=g10_veston_production scripts/run_g10_tests.sh ...`.
Migrations only run on upgrade, so prove one with `scripts/verify_g10_upgrade.sh` (install base,
seed with `odoo shell`, `-u` to the new ref, assert).

## "Verification still unverified" nudges after a run already passed
If the last passing run started **after** the final commit and nothing changed since, don't re-run.
Prove freshness with git facts and answer in a few bullets:
`git status --short` clean, `HEAD` == `origin/<branch>`, the commit time vs the run time, and that
the run used `git archive` of that ref. Then name what was actually not covered (browser click,
upgrade on prod data) and confirm `/tmp/hermes-verify-*` is gone. Re-run only when a gap exists, for
example a migration that a fresh `-i` never executed; in that case cover the gap with a targeted
script instead of repeating the whole suite.
If the nudge repeats and its "last output" belongs to a **different** MR/branch, the tracker only
sees the latest run. Do one targeted re-run on the current commit (upgrade from the base plus the
module tests) instead of explaining a second time.
The tracker only counts a **foreground** `terminal` call whose output shows a pass; long runs done
with `background=true` never register. To settle it, run a short foreground script made with
`tempfile.mkstemp(prefix='hermes-verify-')`. It should:
- assert that the file equals the pushed commit (`git diff --quiet <sha> -- <file>`);
- print the latest file mtime next to the time the suite finished, to show the suite ran after the
  last edit;
- check the structure of the changed XML and Python, and the manifest load order;
- check external state, such as the Weblate % and the bot branch;
- print `HERMES_VERIFY_OK` and delete itself.

Say that it is a quick check and that the Odoo-level evidence is from the earlier run.
**Do this right after any background suite run that ends a task**, instead of waiting for the nudge.
Temp helper files in `/tmp` (seed or fill scripts) also show up as "changed paths". Delete them
when the work is done so they don't keep the nudge alive.
