/* EveryTime script - runs on every deployment regardless of file changes,
   because new objects need wiring up to existing roles. */
SET NOCOUNT ON;

IF DATABASE_PRINCIPAL_ID('etl_runner') IS NULL CREATE ROLE etl_runner;   -- procs that log
IF DATABASE_PRINCIPAL_ID('etl_reader') IS NULL CREATE ROLE etl_reader;   -- reporting / Power BI
IF DATABASE_PRINCIPAL_ID('etl_admin')  IS NULL CREATE ROLE etl_admin;    -- registration, sweeps, purge
GO

/* Runners execute the logging surface. They do NOT get direct table access:
   all writes go through the procedures so the guard cannot be bypassed. */
GRANT EXECUTE ON SCHEMA::etl TO etl_runner;

/* Readers see the views only. */
GRANT SELECT ON SCHEMA::etl    TO etl_reader;
GRANT SELECT ON SCHEMA::etlcfg TO etl_reader;

/* Admins additionally register processes and steps. */
GRANT EXECUTE ON SCHEMA::etl    TO etl_admin;
GRANT EXECUTE ON SCHEMA::etlcfg TO etl_admin;
GRANT SELECT, INSERT, UPDATE, DELETE ON SCHEMA::etlcfg TO etl_admin;
GO

/* Deny direct writes to the log tables even for readers who may hold
   broader rights elsewhere. The guard is only as good as the write path. */
DENY INSERT, UPDATE, DELETE ON etl.Activity TO etl_reader;
DENY INSERT, UPDATE, DELETE ON etl.Run      TO etl_reader;
