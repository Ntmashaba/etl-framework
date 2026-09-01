# ETL Framework — Part 1: Logging and Step-Guard Core

**Status:** Draft for review
**Contract version:** 1.0
**Target platform floor:** SQL Server 2016 SP1 / Azure SQL Database
**Depends on:** nothing

---

## 1. Purpose and scope

This component does two jobs and nothing else:

1. **Records what ran** — processes, runs, steps, attempts, nested spans, events, metrics.
2. **Tells a step whether it should run** — the guard that makes re-running a pipeline from the top a safe resume.

It has no knowledge of files, Excel, SharePoint, scenarios, or any other domain concept. It is installed first, into any SQL database, and every other component is a caller.

### Design rules this component must not break

| # | Rule | Why |
|---|---|---|
| R1 | Logging never participates in the caller's transaction | A rollback would destroy the evidence of why it rolled back |
| R2 | Logging never fails the caller | A full log table degrades to no logging, not a dead production run |
| R3 | The framework holds no step *ordering* | Sequencing belongs to ADF/SSIS, not to config |
| R4 | Step identity is declared inside the step, not passed by the caller | Two orchestrators cannot then disagree about what a step is called |
| R5 | No proc writes outside its own RunID scope | This is what makes concurrent runs safe by construction |
| R6 | Nothing on-prem-only, nothing Azure-only | The database is the artifact that moves |

---

## 2. Schema separation

Three schemas, with different lifecycles. The installer's single most important constraint is that **it only ever writes to `etl`**.

| Schema | Contents | On upgrade |
|---|---|---|
| `etl` | Framework **programmable objects** — procs, views, functions | Recreated wholesale (`CREATE OR ALTER`) |
| `etl` | Framework **tables** — run and activity history | **Migrated.** Never dropped |
| `etlcfg` | Process definitions, step definitions, retry policy, activity types, settings, install history | **Migrated.** Never dropped |
| *client-chosen*, e.g. `scn` | Client business logic procs | **Preserved.** Framework never touches |

> **Correction to an earlier draft.** This originally said the `etl` schema is dropped and recreated wholesale. That is only true of programmable objects. `etl.Run` and `etl.Activity` hold operational history that must survive every upgrade, so they migrate like any other table. The drop-and-recreate boundary is *procs, views and functions*, not *schema*.

Install history lives in `etlcfg` alongside the other durable configuration.

### 2.1 Naming convention

Procedures are schema-qualified and **do not use an `sp_` prefix**. SQL Server resolves any `sp_`-prefixed name against `master` first, which costs a lookup on every call and risks shadowing. `etl.StepBegin`, not `sp_LogStart`.

### 2.2 T-SQL floor

Permitted: JSON functions, `DROP ... IF EXISTS`, filtered indexes, sequences, `OFFSET/FETCH`, `TRY_CONVERT`.

**Not permitted in framework objects:** `STRING_AGG` (2017+), `GENERATE_SERIES` (2022+), `APPROX_*`, linked servers, `xp_cmdshell`, CLR, cross-database references, SQL Agent dependencies, `OPENROWSET`.

This floor is enforced by review and by the conformance install test, not by hope. It is the constraint most likely to be discovered at a client site rather than in review.

---

## 3. Data model

### 3.1 Configuration tables (`etlcfg`)

#### `etlcfg.Process`

One row per job the framework knows about. Registering a process is a design-time act.

```sql
CREATE TABLE etlcfg.Process (
    ProcessID           INT IDENTITY(1,1) NOT NULL,
    ProcessCode         NVARCHAR(100)     NOT NULL,
    ProcessName         NVARCHAR(200)     NOT NULL,
    Description         NVARCHAR(1000)    NULL,
    MaxTotalAttempts    INT               NOT NULL CONSTRAINT DF_Process_MaxTotal DEFAULT (50),
    IsActive            BIT               NOT NULL CONSTRAINT DF_Process_IsActive DEFAULT (1),
    CreatedAtUtc        DATETIME2(3)      NOT NULL CONSTRAINT DF_Process_Created DEFAULT (SYSUTCDATETIME()),
    CreatedBy           NVARCHAR(128)     NOT NULL CONSTRAINT DF_Process_CreatedBy DEFAULT (SUSER_SNAME()),
    CONSTRAINT PK_Process     PRIMARY KEY CLUSTERED (ProcessID),
    CONSTRAINT UQ_ProcessCode UNIQUE (ProcessCode)
);
```

`MaxTotalAttempts` is the global circuit breaker — the total attempt count across all steps in one run, so a pathological retry loop cannot run indefinitely regardless of per-step budgets.

#### `etlcfg.Step`

The vocabulary of steps belonging to a process. **There is deliberately no sequence column.** A sequence number would invite someone to loop over this table and reintroduce orchestration-in-config, which is the thing we decided belongs to ADF/SSIS.

```sql
CREATE TABLE etlcfg.Step (
    StepID                  INT IDENTITY(1,1) NOT NULL,
    ProcessID               INT               NOT NULL,
    StepCode                NVARCHAR(100)     NOT NULL,
    StepName                NVARCHAR(200)     NOT NULL,
    Description             NVARCHAR(1000)    NULL,
    MaxAttempts             INT               NOT NULL CONSTRAINT DF_Step_MaxAttempts DEFAULT (1),
    IsRetryable             BIT               NOT NULL CONSTRAINT DF_Step_IsRetryable DEFAULT (1),
    BackoffSeconds          INT               NOT NULL CONSTRAINT DF_Step_Backoff DEFAULT (0),
    OrphanThresholdSeconds  INT               NOT NULL CONSTRAINT DF_Step_Orphan DEFAULT (3600),
    IsActive                BIT               NOT NULL CONSTRAINT DF_Step_IsActive DEFAULT (1),
    CONSTRAINT PK_Step       PRIMARY KEY CLUSTERED (StepID),
    CONSTRAINT UQ_StepCode   UNIQUE (ProcessID, StepCode),
    CONSTRAINT FK_Step_Process FOREIGN KEY (ProcessID) REFERENCES etlcfg.Process (ProcessID)
);
```

`IsRetryable = 0` matters more than it looks. A validation failure fails identically every time; burning three attempts on it only delays the notification to the person who submitted a bad file.

`OrphanThresholdSeconds` is per step because a parse step and a six-hour recalculation need very different patience before we declare them dead.

#### `etlcfg.ActivityType`

Lets the admin report group generically without the logger understanding any of it. Framework seeds defaults; clients may add rows, and they survive upgrade.

```sql
CREATE TABLE etlcfg.ActivityType (
    ActivityTypeCode  NVARCHAR(50)  NOT NULL,
    DisplayName       NVARCHAR(200) NOT NULL,
    Category          NVARCHAR(50)  NOT NULL,
    IsFrameworkOwned  BIT           NOT NULL CONSTRAINT DF_ActType_Owned DEFAULT (0),
    CONSTRAINT PK_ActivityType PRIMARY KEY CLUSTERED (ActivityTypeCode)
);
```

Seeded values: `RUN`, `STEP`, `SPAN`, `EXTRACT`, `LOAD`, `TRANSFORM`, `VALIDATE`, `EXPORT`, `NOTIFY`.

#### `etlcfg.InstallHistory`

```sql
CREATE TABLE etlcfg.InstallHistory (
    InstallID         INT IDENTITY(1,1) NOT NULL,
    FrameworkVersion  NVARCHAR(20)  NOT NULL,
    ContractVersion   NVARCHAR(20)  NOT NULL,
    Action            NVARCHAR(20)  NOT NULL,  -- Install | Upgrade | Repair
    AppliedAtUtc      DATETIME2(3)  NOT NULL CONSTRAINT DF_Install_At DEFAULT (SYSUTCDATETIME()),
    AppliedBy         NVARCHAR(128) NOT NULL CONSTRAINT DF_Install_By DEFAULT (SUSER_SNAME()),
    Notes             NVARCHAR(1000) NULL,
    CONSTRAINT PK_InstallHistory PRIMARY KEY CLUSTERED (InstallID)
);
```

**Framework version and contract version are tracked separately and deliberately.** A client can be several framework versions behind and remain fine as long as the contract their procs were written against has not changed. Fusing them forces an upgrade every time we fix an internal bug.

### 3.2 Run and activity tables (`etl`)

#### `etl.Run`

One row per execution instance of a process. This is the spine — the thing you resume, the thing results are keyed by, the RLS boundary if one is ever needed.

```sql
CREATE TABLE etl.Run (
    NodeID             UNIQUEIDENTIFIER NOT NULL CONSTRAINT DF_Run_Node DEFAULT (etl.CurrentNodeID()),
    RunID              UNIQUEIDENTIFIER NOT NULL,
    RunSeq             BIGINT IDENTITY(1,1) NOT NULL,
    ProcessID          INT              NOT NULL,
    IsOrigin           BIT              NOT NULL CONSTRAINT DF_Run_Origin DEFAULT (1),
    ParentRunID        UNIQUEIDENTIFIER NULL,
    OrchestratorType   NVARCHAR(50)     NOT NULL,  -- ADF | SSIS | AGENT | MANUAL | OTHER
    OrchestratorRunRef NVARCHAR(200)    NULL,      -- ADF pipeline run id, SSIS execution id, Agent job history id
    TriggeredBy        NVARCHAR(128)    NULL,
    StartedAtUtc       DATETIME2(3)     NOT NULL,
    EndedAtUtc         DATETIME2(3)     NULL,
    Outcome            NVARCHAR(20)     NOT NULL,  -- Started | Succeeded | Failed | Abandoned
    ContextJson        NVARCHAR(MAX)    NULL,
    FrameworkVersion   NVARCHAR(20)     NOT NULL,
    ContractVersion    NVARCHAR(20)     NOT NULL,
    RowVer             ROWVERSION       NOT NULL,
    CONSTRAINT PK_Run       PRIMARY KEY NONCLUSTERED (NodeID, RunID),
    CONSTRAINT FK_Run_Process FOREIGN KEY (ProcessID) REFERENCES etlcfg.Process (ProcessID),
    CONSTRAINT CK_Run_Context CHECK (ContextJson IS NULL OR ISJSON(ContextJson) = 1)
);
CREATE UNIQUE CLUSTERED INDEX CX_Run_Seq ON etl.Run (RunSeq);
CREATE INDEX IX_Run_Process_Started ON etl.Run (ProcessID, StartedAtUtc DESC) INCLUDE (Outcome);
CREATE INDEX IX_Run_Open ON etl.Run (StartedAtUtc) WHERE Outcome = 'Started';
```

The GUID is the run key because it must be mintable by the orchestrator before the row exists and must remain stable across systems. The clustering key is the identity column, because clustering on a random GUID fragments the table badly.

`RunID` may be supplied by the caller or generated by the framework — the caller supplies it when it needs the ID before the database is involved (for example, to name a blob folder before the run row exists).

### 3.3 Multi-database and multi-server runs

ADF and SSIS orchestrate across databases and servers, so **one run can touch several databases**. That is the reason for `NodeID`.

A **node** is one framework installation — one database on one server. Every node gets a `NodeID` (a GUID) generated at install and held in `etlcfg.Setting`. `etl.CurrentNodeID()` reads it.

When a run spans three databases, each writes its own `etl.Run` row under the *same* `RunID`, with different `NodeID`s. The node where the orchestrator started the run has `IsOrigin = 1`; the others record their participation. This is why the primary key is `(NodeID, RunID)` — the run key is shared, the row is not — and why `ActivityID`, a per-node identity value, is only ever meaningful alongside its `NodeID`.

**The guard is always local.** Azure SQL Database has no cross-database queries, so a proc cannot ask a remote log whether it already succeeded. `etl.StepBegin` must therefore execute in the same database as the step it guards, and the two filtered indexes that enforce the guard are local structures. This is not a limitation to work around — a guard that depended on a remote call would fail open on a network blip, which is the worst possible failure mode for it.

**The log may be central.** Aggregating node logs into one store for reporting is a separate, optional concern. `RowVer` exists so incremental forwarding is possible without designing it now; the mechanism is deferred (see D1).

#### `etl.Activity`

Everything below the run: step attempts and arbitrary nested spans. Self-referencing, so depth is unbounded — a proc can open a child span for "recalculate margins" under the step that called it, and it is the same shape of row.

```sql
CREATE TABLE etl.Activity (
    NodeID            UNIQUEIDENTIFIER NOT NULL CONSTRAINT DF_Activity_Node DEFAULT (etl.CurrentNodeID()),
    ActivityID        BIGINT IDENTITY(1,1) NOT NULL,
    RunID             UNIQUEIDENTIFIER NOT NULL,
    ParentActivityID  BIGINT           NULL,
    StepID            INT              NULL,      -- NULL = ad-hoc span, not a registered step
    ActivityTypeCode  NVARCHAR(50)     NOT NULL,
    ActivityName      NVARCHAR(200)    NOT NULL,
    AttemptNo         INT              NOT NULL CONSTRAINT DF_Activity_Attempt DEFAULT (1),
    StartedAtUtc      DATETIME2(3)     NOT NULL,
    EndedAtUtc        DATETIME2(3)     NULL,
    Status            NVARCHAR(20)     NOT NULL,  -- Started | Succeeded | Failed | Abandoned | Skipped
    Message           NVARCHAR(2000)   NULL,
    DetailJson        NVARCHAR(MAX)    NULL,
    CONSTRAINT PK_Activity        PRIMARY KEY CLUSTERED (ActivityID),
    CONSTRAINT FK_Activity_Run    FOREIGN KEY (RunID) REFERENCES etl.Run (RunID),
    CONSTRAINT FK_Activity_Parent FOREIGN KEY (ParentActivityID) REFERENCES etl.Activity (ActivityID),
    CONSTRAINT FK_Activity_Step   FOREIGN KEY (StepID) REFERENCES etlcfg.Step (StepID),
    CONSTRAINT FK_Activity_Type   FOREIGN KEY (ActivityTypeCode) REFERENCES etlcfg.ActivityType (ActivityTypeCode),
    CONSTRAINT CK_Activity_Detail CHECK (DetailJson IS NULL OR ISJSON(DetailJson) = 1)
);

CREATE INDEX IX_Activity_Run ON etl.Activity (RunID, StepID, AttemptNo);

-- Concurrency guard: at most one live attempt per step per run
CREATE UNIQUE INDEX UX_Activity_LiveStep
    ON etl.Activity (RunID, StepID)
    WHERE Status = 'Started' AND StepID IS NOT NULL;

-- Idempotency guard: a step can succeed at most once per run
CREATE UNIQUE INDEX UX_Activity_SucceededStep
    ON etl.Activity (RunID, StepID)
    WHERE Status = 'Succeeded' AND StepID IS NOT NULL;
```

Those two filtered indexes are the whole concurrency and idempotency story, enforced by the engine rather than by procedural checking. Two simultaneous executions of the same step both read "not yet succeeded", both try to insert a `Started` row, and exactly one wins. The loser sees a key violation and backs off — the check and the claim are the same operation, so there is no window between them.

> **Refinement of an earlier decision.** We previously said "insert an attempt row per execution, never update." The concern was not losing the record of a *previous* attempt under a partial update. That concern is fully satisfied here: each attempt gets its own row, and a row is only ever updated to close out the attempt it opened. Transitions are additionally captured in `etl.ActivityEvent` where a full audit trail is wanted. Pure event-sourcing was rejected because it makes the filtered-index guard above impossible to express, and that guard is worth more than the purity.

#### `etl.ActivityEvent`

Point-in-time facts within an activity.

```sql
CREATE TABLE etl.ActivityEvent (
    EventID     BIGINT IDENTITY(1,1) NOT NULL,
    ActivityID  BIGINT         NOT NULL,
    EventAtUtc  DATETIME2(3)   NOT NULL CONSTRAINT DF_Event_At DEFAULT (SYSUTCDATETIME()),
    Severity    NVARCHAR(20)   NOT NULL,  -- Debug | Info | Warning | Error
    EventCode   NVARCHAR(100)  NULL,
    Message     NVARCHAR(4000) NOT NULL,
    DetailJson  NVARCHAR(MAX)  NULL,
    CONSTRAINT PK_ActivityEvent PRIMARY KEY CLUSTERED (EventID),
    CONSTRAINT FK_Event_Activity FOREIGN KEY (ActivityID) REFERENCES etl.Activity (ActivityID)
);
CREATE INDEX IX_Event_Activity ON etl.ActivityEvent (ActivityID, EventAtUtc);
```

#### `etl.ActivityMetric`

Name/value pairs against an activity. Rows read, rows rejected, entities affected, bytes transferred. The logger never knows what any of them mean, which is exactly why reconciliation numbers fall out of it for free.

```sql
CREATE TABLE etl.ActivityMetric (
    ActivityID   BIGINT         NOT NULL,
    MetricCode   NVARCHAR(100)  NOT NULL,
    MetricValue  DECIMAL(38,10) NULL,
    MetricText   NVARCHAR(400)  NULL,
    CONSTRAINT PK_ActivityMetric PRIMARY KEY CLUSTERED (ActivityID, MetricCode),
    CONSTRAINT FK_Metric_Activity FOREIGN KEY (ActivityID) REFERENCES etl.Activity (ActivityID)
);
```

#### `etl.SelfError`

Where the logger records its own failures, since by definition it cannot log them normally. Deliberately minimal, with no foreign keys and no constraints that could themselves fail.

```sql
CREATE TABLE etl.SelfError (
    SelfErrorID   BIGINT IDENTITY(1,1) NOT NULL,
    OccurredAtUtc DATETIME2(3)   NOT NULL CONSTRAINT DF_SelfErr_At DEFAULT (SYSUTCDATETIME()),
    ProcName      NVARCHAR(200)  NULL,
    ErrorNumber   INT            NULL,
    ErrorMessage  NVARCHAR(4000) NULL,
    ContextText   NVARCHAR(4000) NULL,
    CONSTRAINT PK_SelfError PRIMARY KEY CLUSTERED (SelfErrorID)
);
```

---

## 4. Procedure contract (contract version 1.0)

This is the surface every caller is written against. Changes here bump the contract version; changes anywhere else do not.

### 4.1 Run lifecycle

```sql
etl.RunStart
    @ProcessCode        NVARCHAR(100),
    @OrchestratorType   NVARCHAR(50),
    @OrchestratorRunRef NVARCHAR(200) = NULL,
    @TriggeredBy        NVARCHAR(128) = NULL,
    @ContextJson        NVARCHAR(MAX) = NULL,
    @ParentRunID        UNIQUEIDENTIFIER = NULL,
    @RunID              UNIQUEIDENTIFIER = NULL OUTPUT   -- supply to adopt, omit to generate

etl.RunEnd
    @RunID   UNIQUEIDENTIFIER,
    @Outcome NVARCHAR(20),     -- Succeeded | Failed | Abandoned
    @Message NVARCHAR(2000) = NULL
```

`RunStart` is idempotent on `@RunID`: called twice with the same ID it returns the existing run rather than creating a second one. This matters because ADF retrying the first activity of a pipeline must not mint a second run.

### 4.2 Step guard — the important one

```sql
etl.StepBegin
    @RunID      UNIQUEIDENTIFIER,
    @StepCode   NVARCHAR(100),
    @ActivityID BIGINT       = NULL OUTPUT,
    @AttemptNo  INT          = NULL OUTPUT,
    @Action     NVARCHAR(20) = NULL OUTPUT

etl.StepEnd
    @ActivityID BIGINT,
    @Outcome    NVARCHAR(20),   -- Succeeded | Failed
    @Message    NVARCHAR(2000) = NULL,
    @DetailJson NVARCHAR(MAX)  = NULL
```

`@StepCode` resolves within the run's process, taken from `etl.Run.ProcessID`. The caller never passes a process.

`@Action` is the entire contract. Its values:

| `@Action` | Meaning | What the caller does |
|---|---|---|
| `Run` | Proceed | Do the work |
| `Skip` | Already succeeded for this run | `RETURN 0` immediately |
| `Blocked` | Another execution holds the live attempt | `RETURN 0` immediately |
| `Exhausted` | Retry budget spent, or non-retryable and already failed | `RETURN 0`, having recorded the state |

`StepBegin` decides as follows:

1. Run is not `Started` → `Exhausted`.
2. A `Succeeded` attempt exists for this run + step → `Skip`.
3. Total attempts for the run ≥ `Process.MaxTotalAttempts` → `Exhausted`.
4. Failed/abandoned attempts ≥ `Step.MaxAttempts`, or `IsRetryable = 0` and any failed attempt exists → `Exhausted`.
5. Otherwise insert a `Started` attempt row. Key violation on `UX_Activity_LiveStep` → `Blocked`; violation on `UX_Activity_SucceededStep` → `Skip`; success → `Run`.

Note that steps 2 and 5 are both needed. Step 2 is the cheap common path; step 5 is the one that is actually correct under concurrency.

### 4.3 Nested spans, events, metrics

```sql
etl.SpanBegin  @RunID, @ParentActivityID, @ActivityName, @ActivityTypeCode = 'SPAN', @ActivityID OUTPUT
etl.SpanEnd    @ActivityID, @Outcome, @Message = NULL
etl.LogEvent   @ActivityID, @Severity, @Message, @EventCode = NULL, @DetailJson = NULL
etl.LogMetric  @ActivityID, @MetricCode, @MetricValue = NULL, @MetricText = NULL
```

A step passes along the `@ActivityID` it was handed and mints children under it. "Copying a blob to landing" and "recalculating margin" are the same shape of row, at different depths.

### 4.4 Housekeeping

```sql
etl.SweepOrphans @OlderThanMinutes INT = NULL   -- NULL = use per-step thresholds
etl.SweepRuns    @OlderThanMinutes INT = 1440
etl.PurgeLog     @RetainDays INT = 365, @BatchSize INT = 50000
```

`SweepOrphans` closes out `Started` attempts past their step's `OrphanThresholdSeconds` as `Abandoned`. This is not optional: a step killed by timeout, node death, or cancellation writes nothing and sits as `Started` forever. Without the sweep, `UX_Activity_LiveStep` blocks the retry permanently and the run hangs quietly rather than failing. Abandoned attempts count toward the retry budget.

`SweepRuns` marks runs whose last activity is stale and which have no live attempts as `Abandoned`, so the admin report can distinguish "still going" from "died and nobody noticed."

Both sweeps are hosted by the orchestrator, not by SQL Agent — Azure SQL Database has no Agent, and putting scheduling in the database breaks R6.

---

## 5. The two hard rules, in implementation terms

### R1 — Logging must not participate in the caller's transaction

Azure SQL Database has no autonomous transactions, so this is a discipline enforced by the template, not by the engine.

- Logging calls sit **outside** any `BEGIN TRAN` / `ROLLBACK` in the caller.
- Where a proc manages its own transaction and needs to log inside it, buffer to a **table variable** — which survives rollback — and flush after the transaction resolves.
- `etl.StepBegin` must be called before the caller opens a transaction, and `etl.StepEnd` after it closes.

### R2 — Logging must never fail the caller

Every logging proc wraps its body in `TRY`/`CATCH`. The catch writes to `etl.SelfError` and, where the failure is severe, raises to the SQL error log via `RAISERROR (..., WITH LOG)`. It never re-raises to the caller.

The awkward case is `StepBegin`, because it has to return something. **On internal failure it returns `@Action = 'Run'` and `@ActivityID = NULL`.** Work proceeds unlogged rather than production stopping. This is a deliberate trade: a broken logger degrades observability, not availability.

`Blocked` and `Skip` are *not* internal failures — they are real signals and must be distinguished from the catch-all path. The key-violation handling in `StepBegin` therefore inspects the error number rather than swallowing everything.

---

## 6. The step template

Every step proc opens and closes identically. This is shipped as a template so it is not copy-pasted, tidied by someone, and gradually made inconsistent — six months from now two procs disagreeing about what "already succeeded" means is a genuinely nasty bug.

```sql
CREATE OR ALTER PROCEDURE scn.LoadSubmissionRows
    @RunID UNIQUEIDENTIFIER,
    @Debug BIT = 0
AS
BEGIN
    SET NOCOUNT ON;

    -- Step identity is declared HERE, not passed in (R4)
    DECLARE @StepCode NVARCHAR(100) = N'LOAD_SUBMISSION_ROWS';

    DECLARE @ActivityID BIGINT, @AttemptNo INT, @Action NVARCHAR(20);

    EXEC etl.StepBegin
        @RunID      = @RunID,
        @StepCode   = @StepCode,
        @ActivityID = @ActivityID OUTPUT,
        @AttemptNo  = @AttemptNo  OUTPUT,
        @Action     = @Action     OUTPUT;

    IF @Action <> N'Run'
        RETURN 0;                       -- Skip / Blocked / Exhausted all mean "not my turn"

    BEGIN TRY

        ------------------------------------------------------------
        -- BODY: the only part an implementer writes.
        -- Must be idempotent and scoped to @RunID (R5).
        ------------------------------------------------------------

        DELETE FROM scn.SubmissionRow WHERE RunID = @RunID;   -- clear own prior partial output

        INSERT INTO scn.SubmissionRow (RunID, SourceRowNo, ...)
        SELECT @RunID, s.SourceRowNo, ...
        FROM   scn.LandingRow AS s
        WHERE  s.RunID = @RunID;

        EXEC etl.LogMetric @ActivityID, N'RowsLoaded', @@ROWCOUNT;

        ------------------------------------------------------------

        EXEC etl.StepEnd @ActivityID, N'Succeeded';
        RETURN 0;

    END TRY
    BEGIN CATCH

        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;   -- before logging (R1)

        DECLARE @Msg NVARCHAR(2000) = ERROR_MESSAGE();
        EXEC etl.StepEnd @ActivityID, N'Failed', @Msg;

        -- The proc classifies its own error; the orchestrator reacts to whether it threw.
        IF etl.IsTransientError(ERROR_NUMBER()) = 1
            THROW;          -- transient: let ADF/SSIS retry policy engage
        ELSE
            RETURN 1;       -- deterministic: do NOT throw; next activity branches on status

    END CATCH
END
```

### 6.1 The throw-or-return decision

This is the one piece of intelligence the orchestrator cannot supply for itself. ADF cannot tell a deadlock from a validation failure — left alone it will retry both three times, which is wasted time on the second.

So the proc classifies and signals:

- **Transient** (deadlock 1205, timeout, connection reset, Azure SQL throttling 40501/49918/40197, log full 9002) → `THROW`. The orchestrator's own retry engages.
- **Deterministic** (constraint violation, bad data, missing reference, business rule failure) → record the outcome and `RETURN` non-zero **without throwing**. The next activity branches on the status.

`etl.IsTransientError` is a framework function holding the retryable error-number list, so the classification lives in one place rather than in every proc.

### 6.2 What resume looks like now

There is no resume mode. There is no start-from-step-N parameter. There is no restart logic anywhere.

Re-trigger the pipeline from the top. The first N activities call `StepBegin`, get `Skip`, and return in milliseconds. Execution resumes naturally at the first step that has not yet succeeded. The behaviour is identical in ADF, in SSIS, or when a human runs the procs by hand in order.

---

## 7. Reporting views

The admin and audit report is a **framework** report and is built off these. If it ever needs a scenario-specific column, something has leaked downward and should be pushed back up.

```sql
etl.vRunCurrent          -- one row per run: process, state, duration, attempt count, orchestrator
etl.vStepCurrent         -- latest attempt per run+step, with attempt count and final status
etl.vRunHealth           -- runs by process by day: succeeded / failed / abandoned / stalled
etl.vActivityTree        -- recursive CTE over ParentActivityID for drill-down
etl.vRunMetric           -- pivot-friendly metrics by run
```

The critical modelling point carried over from earlier: the report is built off `etl.Run`, which contains **every** run including ones that died before doing anything. Building it off the failure records would make the worst failures invisible.

---

## 8. Conformance process

The installer ships a trivial registered process used to prove an install and to regression-test the framework. It does no real work.

**Process:** `FRAMEWORK_SELFTEST`
**Steps:** `SELFTEST_A` (succeeds), `SELFTEST_B` (succeeds), `SELFTEST_C` (fails deterministically, `MaxAttempts = 2`)

`etl.RunSelfTest` executes it and asserts:

1. A run row is created with `Outcome = 'Started'`.
2. `SELFTEST_A` runs, then on immediate re-execution returns `Skip`.
3. `SELFTEST_C` fails, records an attempt, retries once, then returns `Exhausted`.
4. A manually orphaned `Started` row is closed to `Abandoned` by `SweepOrphans`.
5. Concurrent execution of the same step returns `Blocked` to exactly one caller.
6. Metrics and events attach and are readable through the views.
7. All test data is removed afterwards.

This is what a client site runs to prove the install worked without touching real data, and what we run before every release.

---

## 9. Open decisions

These are still unresolved and are called out rather than silently assumed.

| # | Decision | Status |
|---|---|---|
| D1 | Log placement | **RESOLVED — both supported.** The guard is always local to the database hosting the step (§3.3). The log may additionally be aggregated centrally; `NodeID` and `RowVer` make that possible. The forwarding *mechanism* is deferred until a client needs it — building it before then is speculative |
| D2 | Retention and purge defaults | **RESOLVED — 180 days**, batched delete, overridable via `etlcfg.Setting`. Purge must not remove rows not yet forwarded, once forwarding exists |
| D3 | Whether `ContextJson` needs indexed promotion columns | Assume not until a report needs it |
| D4 | T-SQL floor confirmation — is 2016 low enough for the oldest client instance? | **Still open.** Needs confirming before this is built |
| D5 | Sweep hosting | **RESOLVED — orchestrator's choice.** `etl.SweepOrphans` and `etl.SweepRuns` are plain procs with no scheduling assumption. ADF timer pipeline, SQL Agent job, or Elastic Job — all equivalent to the framework |
| D6 | Whether any step type cannot be made idempotent and needs explicit compensation | Assumed none. Each step type must be checked deliberately as it is written |

---

## 10. What Part 2 covers

- Installer mechanics: preflight checks, install vs upgrade vs repair, rollback on failure, permission model.
- Object-by-object DDL script ordering and the drop/recreate boundary.
- Registration API for processes and steps (`etlcfg.RegisterProcess`, `etlcfg.RegisterStep`), so a client install differs from base by a diffable set of rows.
- Second reference process, to prove the framework is not shaped around a single caller.
