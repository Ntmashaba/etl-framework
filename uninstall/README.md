# Uninstall

These scripts are **not** in `db/`, so grate never runs them. Removing the framework is a deliberate, manual act.

## Order

```
1. Script out your configuration      (see below - do not skip)
2. uninstall/preflight.sql            read-only, read the output
3. uninstall/uninstall.sql            defaults to what-if; set @WhatIf = 0 to execute
```

## Back up your configuration first

Nothing here backs anything up. Log history regenerates by running things again; **registered processes and their tuned retry policy do not**. Save this before you start:

```sql
SELECT ProcessCode, StepCode, StepName, MaxAttempts, IsRetryable,
       BackoffSeconds, OrphanThresholdSeconds
FROM   etl.vProcessStep
WHERE  ProcessCode <> N'FRAMEWORK_SELFTEST'
ORDER  BY ProcessCode, StepCode;
```

If your `RegisterProcess` / `RegisterStep` calls are in source control, as they should be, this is already covered.

## The trap

**Clearing grate's migration history is not optional if you plan to reinstall.**

grate records which one-time scripts have already run. Drop the framework but leave that history in place, and the next deployment skips everything in `up/` — because as far as grate is concerned, those scripts ran. You get procedures and views deployed against tables that no longer exist, and the failure surfaces later, somewhere unhelpful.

`uninstall.sql` handles this with `@ClearGrateHistory = 1`, which is the default. Two settings must match your deployment:

- `@GrateSchema` — matches grate's `--schema` (default `grate`).
- `@RepositoryPath` — matches grate's `--repositorypath`. When set, only that repository's history is cleared, so a database hosting more than one grate-managed repository keeps the others intact. Without it the script clears everything in the grate schema and warns you.

This is why the install command passes `--repositorypath etl-framework`. It costs nothing at install time and makes uninstall precise.

## What is not removed

| | |
|---|---|
| Your step procedures | They live in your schemas. They will fail if called after uninstall |
| Power BI reports | Anything pointing at `etl.v*` will fail to refresh |
| Database users and logins | Only the three framework roles are dropped |
| The database itself | Never touched |

`preflight.sql` lists every object outside `etl` / `etlcfg` that depends on the framework. Dependencies resolved only at runtime — `EXEC` on a variable, dynamic SQL — will not appear there, so grep your codebase for `etl.StepBegin` as well.

## Safety behaviour

`uninstall.sql` aborts rather than proceeding when:

- Any run is still in flight. Stop the orchestrator, or run `etl.SweepRuns`.
- Any object in `etl` or `etlcfg` was not created by the framework. Move it to another schema first.

Both can be overridden with `@Force = 1`. The whole teardown runs in a transaction, so a failure part-way through rolls back and leaves the database as it was.

## Reinstalling afterwards

```bash
grate --connectionstring "..." --sqlfilesdirectory ./db \
      --createdatabase false --silent --repositorypath etl-framework
```

Then re-run your `RegisterProcess` / `RegisterStep` scripts, and `EXEC etl.RunSelfTest` to confirm.
