# ETL Framework — Part 2: Repository Structure and Deployment

**Status:** Draft for review
**Depends on:** Part 1 (Logging and Step-Guard Core)

---

## 1. Principle

There is no installer. There is a repository with a good README, a folder layout, and idempotent SQL.

Clients differ too much to predict: some have Azure DevOps and infrastructure-as-code, some have GitHub Actions, some have an Octopus server, some have a DBA who will run it by hand from a workstation. Writing a bespoke installer means writing the one deployment mechanism that fits none of them.

grate suits this because it is a migration *runner*, not a deployment *platform*. <cite index="2-1">It runs plain SQL — no meta-language, no code, no config, no EF migrations</cite>, and <cite index="8-1">it compiles as a self-contained executable, so there are no significant prerequisites for running it</cite>. Whatever the client's pipeline situation, the command is the same, and it works from a laptop when there is no pipeline at all.

---

## 2. How grate's model maps to our lifecycle rules

<cite index="10-1">grate works with three folder types: **Once** scripts run exactly once per database and never again, **AnyTime** scripts run any time they change, and **EveryTime** scripts run on every execution.</cite>

That maps almost exactly onto the drop-versus-migrate boundary from Part 1:

| Our object class | grate type | Folder | Why |
|---|---|---|---|
| `etl` and `etlcfg` tables | Once | `up` | Operational and configuration history. Migrated forward, never dropped |
| `etl` functions | AnyTime | `functions` | `CREATE OR ALTER`, redeployed when changed |
| `etl` views | AnyTime | `views` | Same |
| `etl` procedures | AnyTime | `sprocs` | Same. This is the "recreated wholesale" boundary |
| Non-table indexes added later | Once | `up` | Index changes are migrations, not redeployments |
| Framework reference data (`etlcfg.ActivityType`) | AnyTime | `runAfterOtherAnyTimeScripts` | Idempotent `MERGE` on code. Client-added rows survive |
| Permissions and role grants | EveryTime | `permissions` | <cite index="10-1">Permissions may include auto-wiring, so they run every time regardless of file changes</cite> |
| Version stamp | EveryTime | `afterMigration` | Writes the `etlcfg.InstallHistory` row |
| Client business logic (`scn` etc.) | — | **not in this repo** | Separate repo, separate lifecycle |

Two properties fall out of this that we would otherwise have to build ourselves:

- **Install and upgrade are the same command.** grate tracks which one-time scripts have run and skips them; anytime scripts redeploy only when their hash changes.
- **Config survives upgrade automatically**, because config lives in tables created by one-time scripts that never run again.

<cite index="10-1">There is deliberately no `down` folder in grate</cite> — which matches our position that rollback of a schema change is a forward migration, not an undo.

---

## 3. Repository layout

```
etl-framework/
│
├── README.md                     ← the actual "installer"
├── VERSION                       ← framework version + contract version
│
├── db/
│   ├── alterDatabase/            (AnyTime)   optional: recovery model, query store
│   ├── runBeforeUp/              (AnyTime)   guard: refuse to run on unsupported edition
│   ├── up/                       (Once)      ALL table DDL and migrations
│   │   ├── 0001_create_schemas.sql
│   │   ├── 0002_etlcfg_setting.sql
│   │   ├── 0003_etlcfg_process.sql
│   │   ├── 0004_etlcfg_step.sql
│   │   ├── 0005_etlcfg_activitytype.sql
│   │   ├── 0006_etlcfg_installhistory.sql
│   │   ├── 0007_etl_run.sql
│   │   ├── 0008_etl_activity.sql
│   │   ├── 0009_etl_activity_guard_indexes.sql
│   │   ├── 0010_etl_activityevent.sql
│   │   ├── 0011_etl_activitymetric.sql
│   │   └── 0012_etl_selferror.sql
│   ├── functions/                (AnyTime)
│   │   ├── etl.CurrentNodeID.sql
│   │   └── etl.IsTransientError.sql
│   ├── views/                    (AnyTime)
│   ├── sprocs/                   (AnyTime)
│   │   ├── etl.RunStart.sql
│   │   ├── etl.RunEnd.sql
│   │   ├── etl.StepBegin.sql
│   │   ├── etl.StepEnd.sql
│   │   ├── ...
│   │   └── etlcfg.RegisterStep.sql
│   ├── runAfterOtherAnyTimeScripts/  (AnyTime)  seed reference data
│   │   ├── 01_seed_activitytype.sql
│   │   └── 02_seed_selftest_process.sql
│   ├── permissions/              (EveryTime)
│   │   └── 01_roles.sql
│   └── afterMigration/           (EveryTime)
│       └── 01_stamp_version.sql
│
├── templates/
│   └── step_procedure_template.sql   ← the guard skeleton from Part 1 §6
│
├── samples/
│   └── register_reference_process.sql
│
├── pipelines/
│   ├── azure-devops.yml
│   └── github-actions.yml
│
└── docs/
    ├── 01-logging-and-step-guard-core.md
    └── 02-repository-and-deployment.md
```

Using grate's **default folder names** means no `--folders` argument is needed. Renaming them is possible but buys nothing and costs every reader who already knows grate.

### 3.1 One script set, not two

Part 1 §3.3 allows a central log hub as well as per-database nodes. Resist making that a second repo or a second folder tree. The hub is a normal install with a config row saying it plays that role; the aggregate views deploy everywhere and are simply unused on a node. A second deployment target doubles the upgrade surface for no benefit.

### 3.2 Numbering convention in `up`

Four-digit prefix, never renumbered, never reordered, never edited once merged. A one-time script that has run on any client database is immutable — grate hashes it and will complain if it changes. Fixing a mistake means a new script with a higher number.

---

## 4. Deployment options in Azure

All of these run the identical command. That is the whole point of the layout above.

```bash
dotnet tool install -g grate
grate --connectionstring "$CONNSTR" --sqlfilesdirectory ./db --schema grate --version "$(cat VERSION)"
```

### 4.1 Azure DevOps Pipelines

The most common client situation. A `.NET tool installer` task, then a script step. Microsoft-hosted agents reach public Azure SQL endpoints directly; a **self-hosted agent** is required where the database sits behind a private endpoint or on-premises. Secrets from a variable group backed by Key Vault, or no secret at all using Entra auth (§4.6).

### 4.2 GitHub Actions

Same shape. `azure/login` with workload identity federation, then run grate with an Entra connection string. Self-hosted runners for private networking, same as above.

### 4.3 Azure Container Instances or Container Apps Jobs

Package grate and the `db` folder into a container, run it as a one-shot job with a user-assigned managed identity. This is the strongest option for VNet-integrated databases and for clients who want deployment to happen entirely inside their own tenant.

One practical gotcha: <cite index="8-1">grate requires ICU — for example `libicu` on Debian Linux</cite>. Alpine-based images will need it added explicitly.

### 4.4 Bicep / ARM `deploymentScripts`

Runs a container as part of an infrastructure deployment, so the database migration is a step in the same IaC apply that creates the server. Appropriate where the client already manages everything through IaC and wants no separate database pipeline.

### 4.5 Existing deployment tooling, or none at all

<cite index="7-1">Octopus Deploy has a community step template for grate database migrations, which can either bundle grate with the package or download it at deploy time</cite>. For clients with no pipeline, the fallback is a workstation: install the tool, run the command with interactive Entra authentication. Same repo, same command, no special path — which is what makes "the README is the installer" a real position rather than an excuse.

### 4.6 Authentication

grate builds on `Microsoft.Data.SqlClient`, so Entra authentication modes are available through the connection string rather than needing anything grate-specific. <cite index="11-1">The `Active Directory Default` keyword works both locally using developer credentials and in Azure using the managed identity, so the same connection string serves both environments</cite> — which removes a class of "works on my machine" deployment failures.

Two caveats to verify against the grate version you pin:

- <cite index="13-1">From `Microsoft.Data.SqlClient` 7.0, Entra dependencies are no longer in the core package; any application supporting Entra authentication modes needs a dependency on `Microsoft.Data.SqlClient.Extensions.Azure`</cite>. Whether this affects a self-contained grate build depends on how it is packaged — test before promising a client it works.
- The managed identity needs a database user: `CREATE USER [<identity>] FROM EXTERNAL PROVIDER;` plus rights to create schemas, tables and procedures.

### 4.7 Two flags that matter for Azure SQL Database

- **Disable database creation.** grate will otherwise attempt to create the database if it is missing. In Azure SQL Database the database must be pre-created by the client or by IaC. grate has an option to suppress creation — confirm the exact flag name against the pinned version and put it in the README's copy-paste command.
- **Set `--schema`.** grate keeps its own bookkeeping tables (scripts run, errors, version). Give it a dedicated schema so it does not sit in `dbo` and confuse anyone reading the database later.

Never use `--drop` in any environment a client can see.

---

## 5. What the README must contain

The README is the deliverable. If it is thin, the "no installer" decision becomes "no deployment story."

1. **Prerequisites** — SQL Server 2016 SP1 / Azure SQL Database, a pre-created database, and the permissions required.
2. **The copy-paste command**, complete with the flags from §4.7.
3. **What gets created** — the three schemas and what lives in each, with the explicit statement that `etlcfg` and client schemas are never dropped.
4. **Verification** — run `etl.RunSelfTest` and confirm it passes. This is how a client proves the install worked without touching real data.
5. **Upgrading** — same command. Nothing else.
6. **Registering a process** — the `RegisterProcess` / `RegisterStep` calls, with the sample from `samples/`.
7. **Writing a step** — point at `templates/step_procedure_template.sql` and the contract in Part 1 §4.
8. **Version and contract compatibility** — which contract versions each framework version implements.

---

## 6. Open items

| # | Item | Status |
|---|---|---|
| E1 | Flag to suppress database creation | **RESOLVED.** `--createdatabase false` (aliases `--create`). It defaults to **true**, so this must be passed explicitly on Azure SQL or grate tries to create the database through a `master` connection the deployment identity usually lacks |
| E2 | Entra auth with a pinned grate build | **Sidestepped.** Pipelines now use `--accesstoken` with a token from `az account get-access-token`, which avoids depending on how grate is packaged. `Authentication=Active Directory Default` remains the local-development path |
| E3 | Pin a grate version, or track latest? | Pin. A migration runner changing under a client is not a risk worth taking |
| E4 | Whether `up` scripts run inside a transaction | **RESOLVED — no.** `--transaction` defaults to off and stays off; several `up` scripts contain DDL across multiple batches |
| E5 | Client logic repo layout | Should it use the same grate structure? Probably, but it is a separate decision |
| E6 | Verification step | **RESOLVED.** `db/afterMigration/99_run_selftest.ENV.CI.sql` runs under `--env CI` and throws on failure, so grate itself fails the build. Removes a second connection and its authentication problem from every pipeline |

### Verified grate defaults

Checked against the current option list rather than assumed:

| Option | Default | Action |
|---|---|---|
| `--createdatabase` | **true** | Must be set to `false` |
| `--databasetype` | `sqlserver` | No flag needed |
| `--schema` | `grate` | No flag needed |
| `--transaction` | false | Leave off |
| `--env` | empty | Set to `CI` in pipelines only |
| Token replacement | enabled | Harmless — no script uses `{{ }}` |
