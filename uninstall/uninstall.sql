/* ==================================================================
   ETL FRAMEWORK - UNINSTALL

   Removes the framework from a database. Does NOT live in db/, so grate
   never runs it. It is a deliberate, manual act.

   DEFAULTS TO WHAT-IF. Nothing is dropped until you set @WhatIf = 0.

   Run uninstall/preflight.sql first and read the output.

   ------------------------------------------------------------------
   THIS SCRIPT DOES NOT BACK ANYTHING UP.
   Script out etlcfg.Process and etlcfg.Step first if you intend to
   reinstall - log history regenerates, tuned retry policy does not.
   ------------------------------------------------------------------
   ================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;

------------------------------------------------------------------
-- SETTINGS
------------------------------------------------------------------
DECLARE @WhatIf             BIT     = 1;          -- 1 = print only. Set to 0 to execute.
DECLARE @DropRoles          BIT     = 1;          -- drop etl_runner / etl_reader / etl_admin
DECLARE @ClearGrateHistory  BIT     = 1;          -- REQUIRED if you intend to reinstall
DECLARE @GrateSchema        SYSNAME = N'grate';   -- must match your --schema value
DECLARE @RepositoryPath     SYSNAME = N'etl-framework';  -- must match --repositorypath, if used
DECLARE @Force              BIT     = 0;          -- proceed despite in-flight runs or foreign objects
------------------------------------------------------------------

DECLARE @sql NVARCHAR(MAX);
DECLARE @Plan TABLE (Seq INT IDENTITY(1,1), Phase NVARCHAR(50), Statement NVARCHAR(MAX));

PRINT '================================================================';
PRINT CASE WHEN @WhatIf = 1 THEN ' UNINSTALL - WHAT-IF MODE (nothing will be changed)'
           ELSE                  ' UNINSTALL - EXECUTING' END;
PRINT ' Database: ' + DB_NAME();
PRINT '================================================================';

IF SCHEMA_ID('etl') IS NULL AND SCHEMA_ID('etlcfg') IS NULL
BEGIN
    PRINT 'Framework is not installed in this database. Nothing to do.';
    RETURN;
END

------------------------------------------------------------------
-- SAFETY CHECKS
------------------------------------------------------------------
IF @Force = 0
BEGIN
    DECLARE @InFlight INT = ISNULL((SELECT COUNT(*) FROM etl.Run WHERE Outcome = N'Started'), 0);
    IF @InFlight > 0
    BEGIN
        DECLARE @m1 NVARCHAR(400) = CONCAT(
            N'ABORTED: ', @InFlight, N' run(s) are still in flight. Stop the orchestrator and let them ',
            N'finish, or run etl.SweepRuns, or set @Force = 1 if you are certain.');
        THROW 51000, @m1, 1;
    END

    /* Objects someone else put in a framework schema. Dropping the schema
       would take them with it. */
    DECLARE @Foreign INT = (
        SELECT COUNT(*) FROM sys.objects AS o
        WHERE SCHEMA_NAME(o.schema_id) IN (N'etl', N'etlcfg')
          AND o.is_ms_shipped = 0 AND o.parent_object_id = 0
          AND o.name NOT IN (
            N'Run', N'Activity', N'ActivityEvent', N'ActivityMetric', N'SelfError',
            N'Process', N'Step', N'ActivityType', N'Setting', N'InstallHistory',
            N'CurrentNodeID', N'GetSettingInt', N'IsTransientError',
            N'RunStart', N'RunEnd', N'StepBegin', N'StepEnd', N'SpanBegin', N'SpanEnd',
            N'LogEvent', N'LogMetric', N'SweepOrphans', N'SweepRuns', N'PurgeLog',
            N'RunSelfTest', N'SelfTest_StepA', N'SelfTest_StepB', N'SelfTest_StepC',
            N'RegisterProcess', N'RegisterStep',
            N'vRun', N'vRunCurrent', N'vRunFailure', N'vRunHealth', N'vRunMetric',
            N'vRunTimeline', N'vStepAttempt', N'vStepCurrent', N'vStepHealth',
            N'vActivityTree', N'vProcessStep', N'vSelfHealth'));

    IF @Foreign > 0
    BEGIN
        DECLARE @m2 NVARCHAR(400) = CONCAT(
            N'ABORTED: ', @Foreign, N' object(s) in etl / etlcfg were not created by the framework. ',
            N'Run preflight.sql to list them, move them to another schema, then retry.');
        THROW 51001, @m2, 1;
    END
END

------------------------------------------------------------------
-- BUILD THE PLAN  (order matters throughout)
------------------------------------------------------------------

-- 1. Procedures. First, so nothing can be called mid-teardown.
INSERT INTO @Plan (Phase, Statement)
SELECT N'1. Procedures',
       N'DROP PROCEDURE ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N';'
FROM   sys.procedures
WHERE  SCHEMA_NAME(schema_id) IN (N'etl', N'etlcfg');

-- 2. Views.
INSERT INTO @Plan (Phase, Statement)
SELECT N'2. Views',
       N'DROP VIEW ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N';'
FROM   sys.views
WHERE  SCHEMA_NAME(schema_id) IN (N'etl', N'etlcfg');

-- 3. Foreign keys, before the tables. Handles the self-referencing FK on
--    etl.Activity and the composite FK to etl.Run without ordering games.
INSERT INTO @Plan (Phase, Statement)
SELECT N'3. Foreign keys',
       N'ALTER TABLE ' + QUOTENAME(SCHEMA_NAME(t.schema_id)) + N'.' + QUOTENAME(t.name)
       + N' DROP CONSTRAINT ' + QUOTENAME(fk.name) + N';'
FROM   sys.foreign_keys AS fk
JOIN   sys.tables AS t ON t.object_id = fk.parent_object_id
WHERE  SCHEMA_NAME(t.schema_id) IN (N'etl', N'etlcfg');

-- 4. Tables.
INSERT INTO @Plan (Phase, Statement)
SELECT N'4. Tables',
       N'DROP TABLE ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N';'
FROM   sys.tables
WHERE  SCHEMA_NAME(schema_id) IN (N'etl', N'etlcfg');

-- 5. Functions. After views and procedures, which reference them.
INSERT INTO @Plan (Phase, Statement)
SELECT N'5. Functions',
       N'DROP FUNCTION ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N';'
FROM   sys.objects
WHERE  SCHEMA_NAME(schema_id) IN (N'etl', N'etlcfg')
  AND  type IN (N'FN', N'IF', N'TF');

-- 6. Roles. Members must be removed before a role can be dropped.
IF @DropRoles = 1
BEGIN
    INSERT INTO @Plan (Phase, Statement)
    SELECT N'6. Role members',
           N'ALTER ROLE ' + QUOTENAME(r.name) + N' DROP MEMBER ' + QUOTENAME(m.name) + N';'
    FROM   sys.database_role_members AS drm
    JOIN   sys.database_principals AS r ON r.principal_id = drm.role_principal_id
    JOIN   sys.database_principals AS m ON m.principal_id = drm.member_principal_id
    WHERE  r.name IN (N'etl_runner', N'etl_reader', N'etl_admin');

    INSERT INTO @Plan (Phase, Statement)
    SELECT N'7. Roles', N'DROP ROLE ' + QUOTENAME(name) + N';'
    FROM   sys.database_principals
    WHERE  name IN (N'etl_runner', N'etl_reader', N'etl_admin') AND type = 'R';
END

-- 8. Schemas, once empty.
IF SCHEMA_ID('etl') IS NOT NULL
    INSERT INTO @Plan (Phase, Statement) VALUES (N'8. Schemas', N'DROP SCHEMA [etl];');
IF SCHEMA_ID('etlcfg') IS NOT NULL
    INSERT INTO @Plan (Phase, Statement) VALUES (N'8. Schemas', N'DROP SCHEMA [etlcfg];');

-- 9. grate migration history. THE STEP PEOPLE SKIP.
--
--    grate records which one-time scripts have run. Leave those rows and the
--    next deployment skips everything in up/, because grate believes those
--    scripts already ran. You end up with procedures and views deployed
--    against tables that do not exist, and the failure appears later,
--    somewhere unhelpful.
IF @ClearGrateHistory = 1
BEGIN
    DECLARE @ScriptsRun NVARCHAR(300) = QUOTENAME(@GrateSchema) + N'.[ScriptsRun]';
    DECLARE @ScriptErr  NVARCHAR(300) = QUOTENAME(@GrateSchema) + N'.[ScriptsRunErrors]';
    DECLARE @Version    NVARCHAR(300) = QUOTENAME(@GrateSchema) + N'.[Version]';

    IF OBJECT_ID(@ScriptsRun) IS NULL
        PRINT '!! No grate history found at ' + @ScriptsRun + '. Check @GrateSchema. '
            + 'If the history lives elsewhere and is not cleared, a REINSTALL WILL BE BROKEN.';
    ELSE
    BEGIN
        /* Prefer scoping by repository path, so a database hosting more than
           one grate-managed repository keeps the others intact. Falls back to
           clearing everything when the column or value is not available. */
        IF EXISTS (SELECT 1 FROM sys.columns
                   WHERE object_id = OBJECT_ID(@Version) AND name = N'repository_path')
           AND @RepositoryPath IS NOT NULL
        BEGIN
            INSERT INTO @Plan (Phase, Statement) VALUES (N'9. grate history',
                N'DELETE sr FROM ' + @ScriptsRun + N' AS sr JOIN ' + @Version
                + N' AS v ON v.id = sr.version_id WHERE v.repository_path = '''
                + REPLACE(@RepositoryPath, '''', '''''') + N''';');

            IF OBJECT_ID(@ScriptErr) IS NOT NULL
                INSERT INTO @Plan (Phase, Statement) VALUES (N'9. grate history',
                    N'DELETE se FROM ' + @ScriptErr + N' AS se JOIN ' + @Version
                    + N' AS v ON v.id = se.version_id WHERE v.repository_path = '''
                    + REPLACE(@RepositoryPath, '''', '''''') + N''';');

            INSERT INTO @Plan (Phase, Statement) VALUES (N'9. grate history',
                N'DELETE FROM ' + @Version + N' WHERE repository_path = '''
                + REPLACE(@RepositoryPath, '''', '''''') + N''';');
        END
        ELSE
        BEGIN
            PRINT '!! Clearing ALL grate history in ' + @GrateSchema
                + '. If this database hosts another grate-managed repository, stop and '
                + 'set @RepositoryPath instead (and deploy with --repositorypath).';

            INSERT INTO @Plan (Phase, Statement) VALUES (N'9. grate history', N'DELETE FROM ' + @ScriptsRun + N';');
            IF OBJECT_ID(@ScriptErr) IS NOT NULL
                INSERT INTO @Plan (Phase, Statement) VALUES (N'9. grate history', N'DELETE FROM ' + @ScriptErr + N';');
            IF OBJECT_ID(@Version) IS NOT NULL
                INSERT INTO @Plan (Phase, Statement) VALUES (N'9. grate history', N'DELETE FROM ' + @Version + N';');
        END
    END
END

------------------------------------------------------------------
-- EXECUTE OR PRINT
------------------------------------------------------------------
PRINT '';
PRINT 'Plan (' + CAST((SELECT COUNT(*) FROM @Plan) AS VARCHAR(10)) + ' statements):';
PRINT '';

SELECT Seq, Phase, Statement FROM @Plan ORDER BY Seq;

IF @WhatIf = 1
BEGIN
    PRINT '';
    PRINT 'WHAT-IF MODE - nothing was changed.';
    PRINT 'Set @WhatIf = 0 at the top of this script to execute the plan above.';
    RETURN;
END

DECLARE @Seq INT, @Phase NVARCHAR(50), @LastPhase NVARCHAR(50) = N'';

BEGIN TRANSACTION;
BEGIN TRY

    DECLARE plan_cursor CURSOR LOCAL FAST_FORWARD FOR
        SELECT Seq, Phase, Statement FROM @Plan ORDER BY Seq;

    OPEN plan_cursor;
    FETCH NEXT FROM plan_cursor INTO @Seq, @Phase, @sql;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF @Phase <> @LastPhase
        BEGIN
            PRINT '';
            PRINT '--- ' + @Phase + ' ---';
            SET @LastPhase = @Phase;
        END

        PRINT '  ' + @sql;
        EXEC sys.sp_executesql @sql;

        FETCH NEXT FROM plan_cursor INTO @Seq, @Phase, @sql;
    END

    CLOSE plan_cursor;
    DEALLOCATE plan_cursor;

    COMMIT TRANSACTION;

    PRINT '';
    PRINT '================================================================';
    PRINT ' Uninstall complete.';
    PRINT '';
    PRINT ' Reminders:';
    PRINT '  - Step procedures in your own schemas were NOT removed. They now';
    PRINT '    reference objects that no longer exist and will fail if called.';
    PRINT '  - Power BI reports pointing at etl.v* views will fail to refresh.';
    PRINT '  - Registered processes and steps are gone. Re-run your';
    PRINT '    RegisterProcess / RegisterStep scripts after reinstalling.';
    PRINT '================================================================';

END TRY
BEGIN CATCH
    IF CURSOR_STATUS('local', 'plan_cursor') >= 0
    BEGIN
        CLOSE plan_cursor;
        DEALLOCATE plan_cursor;
    END

    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;

    PRINT '';
    PRINT 'UNINSTALL FAILED AND WAS ROLLED BACK. The database is unchanged.';
    PRINT 'Failing statement: ' + ISNULL(@sql, '(none)');
    THROW;
END CATCH
