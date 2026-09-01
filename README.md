# ETL Framework

A generic, orchestrator-agnostic ETL logging and step-guard core for SQL Server and Azure SQL.

It does two things and nothing else:

1. **Records what ran** — processes, runs, steps, attempts, nested spans, events, metrics.
2. **Tells a step whether it should run** — the guard that makes re-running a pipeline from the top a safe resume.

It knows nothing about files, Excel, SharePoint, or any business domain. Those live in callers.

---

## There is no installer

There is this README, a folder of idempotent SQL, and [grate](https://github.com/grate-devs/grate).

Clients differ too much to predict — some have Azure DevOps and IaC, some have GitHub Actions, some have a DBA who will run it by hand. A bespoke installer would be the one deployment mechanism that fits none of them.

**Install and upgrade are the same command.** grate tracks which one-time scripts have run and skips them; procedures and views redeploy only when their content changes.

---

## Prerequisites

| | |
|---|---|
| Engine | SQL Server 2016 SP1 (13.x) or later, or Azure SQL Database / Managed Instance |
| Database | **Pre-created.** This repo never creates a database |
| Permissions | `CREATE SCHEMA`, `CREATE TABLE`, `CREATE PROCEDURE`, `CREATE VIEW`, `CREATE FUNCTION`, `CREATE ROLE` |
| Tool | .NET SDK or runtime, to install grate as a global tool |

The platform floor is enforced: `db/beforeMigration/0001_platform_guard.sql` refuses to deploy onto an older engine before anything is created.

---

## Install

```bash
dotnet tool install -g grate

grate \
  --connectionstring "Server=tcp:myserver.database.windows.net,1433;Database=mydb;Authentication=Active Directory Default;Encrypt=True;" \
  --sqlfilesdirectory ./db \
  --createdatabase false \
  --repositorypath etl-framework \
  --silent \
  --version 0.1.0
```

Then verify:

```sql
EXEC etl.RunSelfTest;
```

It returns one row per assertion and throws if any failed, so a pipeline can call it and fail the build.

### `--createdatabase false` is required on Azure SQL

**This is not optional and it is not obvious.** grate creates the target database if it is missing, and that behaviour is *on by default*. To do it, grate opens a second connection using the admin connection string, which defaults to your connection string with the database swapped for `master`.

On Azure SQL Database your deployment identity typically has no login in `master`, so the run fails before executing a single script. And if it does have rights, you get an unintended database at whatever default tier grate picks.

Azure SQL databases are created by the client or by IaC. This repo never creates one.

### Other flags

| Flag | Why |
|---|---|
| `--silent` | Never block waiting for input in a pipeline |
| `--repositorypath` | Tags grate's history rows with this repository. Costs nothing now; lets `uninstall/` clear precisely this framework's history without touching another grate-managed repo in the same database |
| `--version` | grate's own version stamp. The framework separately records framework and contract versions in `etlcfg.InstallHistory` |
| `--env CI` | Runs scripts named `*.ENV.CI.sql` — used here to run the self-test automatically after deployment. Omit in production |

Defaults that are already correct, so no flag needed: `--databasetype` is `sqlserver`, `--schema` is `grate`, `--transaction` is off (leave it off — several scripts contain DDL in multiple batches).

**Never use `--drop`** in any environment a client can see. Avoid `--warnononetimescriptchanges` too: it silently accepts edits to `up/` scripts that have already run somewhere, which is exactly the thing that makes two client databases diverge without anyone noticing.

### Authentication

Two options, both fine.

**Access token** — the more predictable choice in a pipeline, because it sidesteps how grate happens to be packaged:

```bash
TOKEN=$(az account get-access-token --resource https://database.windows.net/ --query accessToken -o tsv)

grate --connectionstring "Server=tcp:myserver.database.windows.net,1433;Database=mydb;Encrypt=True;" \
      --accesstoken "$TOKEN" --sqlfilesdirectory ./db --createdatabase false --silent
```

The connection string must carry no user or password when using a token.

**Entra in the connection string** — `Authentication=Active Directory Default` works both locally (developer credentials) and in Azure (managed identity), so one connection string serves both. Worth knowing: from `Microsoft.Data.SqlClient` 7.0 the Entra dependencies moved out of the core package into `Microsoft.Data.SqlClient.Extensions.Azure`, so test this against your pinned grate version rather than assuming.

Either way the identity needs a database user:

```sql
CREATE USER [my-identity] FROM EXTERNAL PROVIDER;
ALTER ROLE db_owner ADD MEMBER [my-identity];   -- for deployment only
```

On Linux containers grate needs ICU (`libicu`); Alpine images need it added explicitly.

---

## What gets created

| Schema | Contents | On upgrade |
|---|---|---|
| `etl` | Procedures, views, functions | Recreated wholesale |
| `etl` | `Run`, `Activity`, `ActivityEvent`, `ActivityMetric`, `SelfError` | **Migrated. Never dropped** |
| `etlcfg` | `Process`, `Step`, `ActivityType`, `Setting`, `InstallHistory` | **Migrated. Never dropped** |
| your schema | Your business logic | Framework never touches it |

Three database roles: `etl_runner` (execute the logging surface), `etl_reader` (read the views — for Power BI), `etl_admin` (register processes, run sweeps and purge).

Runners get **no direct table access**. All writes go through the procedures, because the guard is only as good as the write path.

---

## Concepts

**Process** — the parent job. **Step** — a named unit of work within it. **Run** — one execution of a process. **Attempt** — one execution of a step within a run.

### The step registry has no ordering column

This is deliberate and load-bearing. Sequencing belongs to the orchestrator — the ADF pipeline or the SSIS package. A sequence number in config would invite someone to loop over it, which reintroduces orchestration-in-config.

The registry exists so that a typo'd step code **fails at the call** rather than silently logging a step nobody checks. It is a vocabulary, not a sequence.

### Resume is just re-running from the top

Every step proc opens with `etl.StepBegin` and does nothing unless it returns `@Action = 'Run'`:

| `@Action` | Meaning |
|---|---|
| `Run` | Do the work |
| `Skip` | Already succeeded for this run |
| `Blocked` | Another execution holds the live attempt |
| `Exhausted` | Retry budget spent, or non-retryable and already failed |

So a failed run is resumed by re-triggering the pipeline. The first N activities return `Skip` in milliseconds and execution resumes at the first step that has not yet succeeded.

**There is no resume mode, no start-from-step-N parameter, and no restart logic anywhere.** The behaviour is identical in ADF, in SSIS, or when someone runs the procs by hand — see `samples/run_a_process_by_hand.sql`.

### The guard is two filtered indexes

`UX_Activity_LiveStep` and `UX_Activity_SucceededStep` in `db/up/0009_*`. Two simultaneous executions of the same step both read "not yet succeeded", both try to insert, and exactly one wins. The check and the claim are the same operation, so there is no window between looking and claiming.

Do not replace these with application-level checks.

### Transient versus deterministic failure

ADF cannot tell a deadlock from a validation failure — left alone it retries both. So the step classifies its own error and signals:

- **Transient** → `THROW`, and the orchestrator's retry policy engages.
- **Deterministic** → record the outcome and `RETURN` without throwing; the next activity branches on status.

`etl.IsTransientError` holds the error-number list in one place.

### Two rules the framework will not break

1. **Logging never participates in the caller's transaction.** A rollback would destroy the evidence of why it rolled back. Azure SQL has no autonomous transactions, so this is enforced by the template: log outside your transaction, and where you must log inside one, buffer to a table variable (which survives rollback) and flush after.
2. **Logging never fails the caller.** Every logging proc swallows its own errors into `etl.SelfError`. If `etl.StepBegin` itself breaks it returns `Run` with a null activity — work proceeds unlogged rather than production stopping. A broken logger costs observability, not availability.

   *One deliberate exception:* an unregistered step or process code throws. That is a development-time error, and the registry exists precisely to catch it.

Check `etl.vSelfHealth` periodically. Rows there mean logging degraded and work may have run unlogged. Empty is the expected state.

---

## Registering a process

```sql
EXEC etlcfg.RegisterProcess
     @ProcessCode = N'MY_JOB', @ProcessName = N'My nightly job';

EXEC etlcfg.RegisterStep
     @ProcessCode            = N'MY_JOB',
     @StepCode               = N'LOAD_SOURCE',
     @StepName               = N'Load source data',
     @MaxAttempts            = 3,     -- network-bound, worth retrying
     @IsRetryable            = 1,
     @OrphanThresholdSeconds = 900;   -- how long before a killed attempt is declared dead
```

Both are idempotent, so keep them in source control and re-run on every deployment. See `samples/register_reference_process.sql`.

Set `@IsRetryable = 0` for anything that fails identically every time — a validation step, for instance. Burning three attempts on it only delays the notification.

## Writing a step

Copy `templates/step_procedure_template.sql`. Change the procedure name, the `@StepCode`, and the body. Nothing else.

The step code is declared **inside** the proc, not passed in, so identity travels with the logic and two orchestrators cannot disagree about what a step is called.

Your body must be idempotent and scoped to `@RunID`. Clear this step's own prior output before writing — that way a partial write from a killed attempt is cleaned up as a side effect rather than needing detection. **No proc ever writes outside its own run scope**; that is what makes concurrent runs safe.

---

## Reporting views

Everything the admin and audit report needs. `etl_reader` can select all of them.

| View | Grain | Use |
|---|---|---|
| `etl.vRun` | one row per run | **The primary fact.** Duration, outcome, step and attempt counts |
| `etl.vRunCurrent` | in-flight runs | What is happening now, current step, `HealthState` |
| `etl.vRunFailure` | one row per failed attempt | What alerting reads from |
| `etl.vRunHealth` | process × day | Success rate, durations, throughput |
| `etl.vStepAttempt` | one row per attempt | Retry analysis — a step that succeeded on attempt three shows all three |
| `etl.vStepCurrent` | latest attempt per run+step | Where a run got to, plus `NextAction` — what `StepBegin` would decide right now |
| `etl.vStepHealth` | step × day | Which steps are flaky versus genuinely broken |
| `etl.vActivityTree` | recursive | Drill-down through nested spans, with `Depth` and `SortPath` |
| `etl.vRunTimeline` | one row per activity | Gantt-shaped, with offsets from run start pre-computed |
| `etl.vRunMetric` | one row per metric | Reconciliation numbers with run and step context |
| `etl.vProcessStep` | config | Dimension table for the registry |
| `etl.vSelfHealth` | logger errors | Should be empty |

`etl.vRun` is built off the `Run` table, which contains **every** run — including ones that died before doing anything at all. Building the report off failures or activities instead would make the worst failures invisible. This matters more than it sounds.

For Power BI: `vProcessStep` as a dimension, `vRun` / `vStepAttempt` / `vRunMetric` as facts, and your own date table joined on `StartedDate`.

---

## Housekeeping

These are plain procedures with no scheduling assumption. Host them wherever you like — an ADF timer pipeline, a SQL Agent job, an Elastic Job. All equivalent to the framework.

```sql
EXEC etl.SweepOrphans;    -- every 5-15 minutes
EXEC etl.SweepRuns;       -- hourly
EXEC etl.PurgeLog;        -- nightly or weekly
```

**`SweepOrphans` is not optional.** A step killed by timeout, node death or cancellation writes nothing and sits as `Started` forever. Without the sweep, `UX_Activity_LiveStep` blocks the retry permanently and the run hangs quietly rather than failing. Abandoned attempts count toward the retry budget.

Retention defaults to 180 days, in `etlcfg.Setting`.

---

## Multi-database and multi-server runs

ADF and SSIS orchestrate across databases and servers, so one run can touch several. A **node** is one framework installation — one database on one server, identified by a `NodeID` generated at install.

When a run spans three databases, each writes its own `etl.Run` row under the *same* `RunID` with a different `NodeID`. The node where the run started has `IsOrigin = 1`.

**The guard is always local.** Azure SQL has no cross-database queries, so a proc cannot ask a remote log whether it already succeeded — and it shouldn't, because a guard that depends on a network call fails open on a blip, which is the worst possible failure mode for it. Install the framework in every database that hosts steps.

Aggregating node logs into one store for reporting is a separate, optional concern. `NodeID` and `RowVer` exist so incremental forwarding is possible; the mechanism is deliberately not built until a client needs it.

---

## Repository layout

```
db/
  beforeMigration/              EveryTime   platform guard
  up/                           Once        ALL table DDL and migrations
  functions/                    AnyTime
  views/                        AnyTime     numeric prefixes force dependency order
  sprocs/                       AnyTime
  runAfterOtherAnyTimeScripts/  AnyTime     seed reference data, register self-test
  permissions/                  EveryTime   roles and grants
  afterMigration/               EveryTime   version stamp, self-test (CI only)
uninstall/                                  preflight and teardown (grate never runs these)
templates/                                  step procedure skeleton
samples/                                    registration and manual-run examples
pipelines/                                  Azure DevOps and GitHub Actions
tools/                                      static checks
docs/                                       design documents
```

Scripts in `up/` are **immutable once merged** — grate hashes them and will complain if one changes after running anywhere. Fix a mistake with a new script at a higher number. Never renumber.

Views carry numeric prefixes because grate deploys AnyTime scripts alphabetically, and `vRunFailure` depends on `vStepAttempt`, which would otherwise deploy after it.

---

## Uninstalling

```
uninstall/preflight.sql     read-only inventory: data, dependencies, in-flight runs
uninstall/uninstall.sql     defaults to what-if; set @WhatIf = 0 to execute
```

Both live outside `db/`, so grate never runs them. See `uninstall/README.md`.

One thing to know before you need it: **clearing grate's migration history is part of the uninstall.** Drop the framework but leave that history and the next deployment skips everything in `up/`, because grate believes those scripts already ran — leaving procedures and views deployed against tables that no longer exist. `uninstall.sql` does this by default.

## Static check

```bash
python3 tools/check_columns.py db
```

Catches column references that do not exist on their source object — the `Invalid column name` class of error. Worth running before every commit, because `CREATE PROCEDURE` uses **deferred name resolution**: a bad column reference inside a procedure deploys perfectly cleanly and only fails when the procedure actually runs. Views fail loudly at deployment; procedures do not.

Exit code is 1 on any problem, so it can gate a pipeline.

## Portability constraints

The database is the artifact that moves, so framework objects must run unchanged on Azure SQL Database, Managed Instance and on-premises SQL Server 2016+.

**Not permitted in framework objects:** `STRING_AGG` (2017+), `GENERATE_SERIES` (2022+), `APPROX_*`, linked servers, `xp_cmdshell`, CLR, cross-database references, SQL Agent dependencies, `OPENROWSET`.

Enforced by review and by the self-test, not by hope. This is the constraint most likely to be discovered at a client site rather than in review.

---

## Versioning

Framework version and contract version are tracked separately in `etlcfg.InstallHistory`. A client can be several framework versions behind and remain fine, provided the contract their procs were written against has not changed.

Bump both in `db/afterMigration/01_stamp_version.sql` and keep `/VERSION` in sync as part of a release.

## Status

Version 0.1.0, contract 1.0. **Not yet executed against a live SQL Server** — the SQL is parse-checked and structurally verified but unvalidated at runtime. `EXEC etl.RunSelfTest` is the first thing to run, and expect to fix things.
