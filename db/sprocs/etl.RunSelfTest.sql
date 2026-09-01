/* ==================================================================
   etl.RunSelfTest

   Proves an install works without touching real data. Run it after every
   install and upgrade, and as a regression suite before every release.

   Returns one row per assertion. Throws at the end if any failed, so a
   deployment pipeline can call it and fail the build.

   Cleans up after itself unless @KeepData = 1.
   ================================================================== */
CREATE OR ALTER PROCEDURE etl.RunSelfTest
    @KeepData BIT = 0
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Results TABLE (
        Seq       INT IDENTITY(1,1),
        TestName  NVARCHAR(200),
        Expected  NVARCHAR(200),
        Actual    NVARCHAR(200),
        Passed    BIT
    );

    DECLARE @NodeID UNIQUEIDENTIFIER = etl.CurrentNodeID();
    DECLARE @RunID  UNIQUEIDENTIFIER = NEWID();
    DECLARE @ActivityID BIGINT, @AttemptNo INT, @Action NVARCHAR(20);
    DECLARE @Cnt INT, @Txt NVARCHAR(200);

    BEGIN TRY

        /* ---- 0. Preconditions -------------------------------------- */
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        SELECT N'NodeID is configured', N'not null',
               ISNULL(CONVERT(NVARCHAR(50), @NodeID), N'null'),
               CASE WHEN @NodeID IS NOT NULL THEN 1 ELSE 0 END;

        /* ---- 1. Run opens ------------------------------------------ */
        EXEC etl.RunStart
             @ProcessCode      = N'FRAMEWORK_SELFTEST',
             @OrchestratorType = N'MANUAL',
             @TriggeredBy      = N'etl.RunSelfTest',
             @RunID            = @RunID OUTPUT;

        SELECT @Txt = Outcome FROM etl.Run WHERE NodeID = @NodeID AND RunID = @RunID;
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'RunStart creates a Started run', N'Started', ISNULL(@Txt, N'(no row)'),
                CASE WHEN @Txt = N'Started' THEN 1 ELSE 0 END);

        /* ---- 2. RunStart is idempotent ------------------------------ */
        EXEC etl.RunStart
             @ProcessCode = N'FRAMEWORK_SELFTEST', @OrchestratorType = N'MANUAL',
             @RunID = @RunID OUTPUT;

        SELECT @Cnt = COUNT(*) FROM etl.Run WHERE NodeID = @NodeID AND RunID = @RunID;
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'RunStart is idempotent on RunID', N'1', CONVERT(NVARCHAR(20), @Cnt),
                CASE WHEN @Cnt = 1 THEN 1 ELSE 0 END);

        /* ---- 3. A step runs ----------------------------------------- */
        EXEC etl.SelfTest_StepA @RunID = @RunID;

        SELECT @Txt = Status FROM etl.vStepCurrent
        WHERE NodeID = @NodeID AND RunID = @RunID AND StepCode = N'SELFTEST_A';

        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'Step A succeeds', N'Succeeded', ISNULL(@Txt, N'(none)'),
                CASE WHEN @Txt = N'Succeeded' THEN 1 ELSE 0 END);

        /* ---- 4. THE GUARD: re-running a succeeded step skips -------- */
        EXEC etl.StepBegin @RunID = @RunID, @StepCode = N'SELFTEST_A',
             @ActivityID = @ActivityID OUTPUT, @AttemptNo = @AttemptNo OUTPUT, @Action = @Action OUTPUT;

        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'Succeeded step returns Skip (resume from top works)', N'Skip', ISNULL(@Action, N'(null)'),
                CASE WHEN @Action = N'Skip' THEN 1 ELSE 0 END);

        SELECT @Cnt = COUNT(*) FROM etl.Activity
        WHERE NodeID = @NodeID AND RunID = @RunID AND StepID = (SELECT StepID FROM etl.vProcessStep
            WHERE ProcessCode = N'FRAMEWORK_SELFTEST' AND StepCode = N'SELFTEST_A');

        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'Skip does not create a second attempt', N'1', CONVERT(NVARCHAR(20), @Cnt),
                CASE WHEN @Cnt = 1 THEN 1 ELSE 0 END);

        /* ---- 5. Metrics attach and are readable --------------------- */
        SELECT @Cnt = COUNT(*) FROM etl.vRunMetric
        WHERE NodeID = @NodeID AND RunID = @RunID AND MetricCode = N'RowsRead';

        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'Metrics surface through etl.vRunMetric', N'1', CONVERT(NVARCHAR(20), @Cnt),
                CASE WHEN @Cnt = 1 THEN 1 ELSE 0 END);

        /* ---- 6. Second step runs ------------------------------------ */
        EXEC etl.SelfTest_StepB @RunID = @RunID;

        SELECT @Cnt = StepsSucceeded FROM etl.vRun WHERE NodeID = @NodeID AND RunID = @RunID;
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'vRun reports two succeeded steps', N'2', CONVERT(NVARCHAR(20), ISNULL(@Cnt, -1)),
                CASE WHEN @Cnt = 2 THEN 1 ELSE 0 END);

        /* ---- 7. CONCURRENCY: a live attempt blocks a second one ----- */
        /* A live attempt cannot be faked on a step that already succeeded
           (the success guard fires first), so use step C. */
        DECLARE @StepCID INT = (SELECT StepID FROM etl.vProcessStep
                                WHERE ProcessCode = N'FRAMEWORK_SELFTEST' AND StepCode = N'SELFTEST_C');

        INSERT INTO etl.Activity (NodeID, RunID, StepID, ActivityTypeCode, ActivityName,
                                  AttemptNo, StartedAtUtc, Status)
        VALUES (@NodeID, @RunID, @StepCID, N'STEP', N'Simulated concurrent attempt',
                1, DATEADD(MINUTE, -10, SYSUTCDATETIME()), N'Started');

        DECLARE @SimulatedID BIGINT = CONVERT(BIGINT, SCOPE_IDENTITY());

        EXEC etl.StepBegin @RunID = @RunID, @StepCode = N'SELFTEST_C',
             @ActivityID = @ActivityID OUTPUT, @AttemptNo = @AttemptNo OUTPUT, @Action = @Action OUTPUT;

        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'Live attempt blocks a concurrent execution', N'Blocked', ISNULL(@Action, N'(null)'),
                CASE WHEN @Action = N'Blocked' THEN 1 ELSE 0 END);

        /* ---- 8. ORPHAN SWEEP closes the killed attempt -------------- */
        DECLARE @Swept INT;
        EXEC etl.SweepOrphans @OlderThanMinutes = 1, @RowsAbandoned = @Swept OUTPUT;

        SELECT @Txt = Status FROM etl.Activity WHERE ActivityID = @SimulatedID;
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'SweepOrphans abandons a killed attempt', N'Abandoned', ISNULL(@Txt, N'(none)'),
                CASE WHEN @Txt = N'Abandoned' THEN 1 ELSE 0 END);

        /* ---- 9. Retry budget: C fails, retries, then exhausts ------- */
        EXEC etl.SelfTest_StepC @RunID = @RunID;   -- attempt 2 (attempt 1 was abandoned)

        EXEC etl.StepBegin @RunID = @RunID, @StepCode = N'SELFTEST_C',
             @ActivityID = @ActivityID OUTPUT, @AttemptNo = @AttemptNo OUTPUT, @Action = @Action OUTPUT;

        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'Retry budget exhausts after MaxAttempts', N'Exhausted', ISNULL(@Action, N'(null)'),
                CASE WHEN @Action = N'Exhausted' THEN 1 ELSE 0 END);

        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        SELECT N'Abandoned attempts count toward the budget', N'2',
               CONVERT(NVARCHAR(20), COUNT(*)),
               CASE WHEN COUNT(*) = 2 THEN 1 ELSE 0 END
        FROM etl.Activity
        WHERE NodeID = @NodeID AND RunID = @RunID AND StepID = @StepCID
          AND Status IN (N'Failed', N'Abandoned');

        /* ---- 10. Unregistered step code fails loudly ---------------- */
        BEGIN TRY
            EXEC etl.StepBegin @RunID = @RunID, @StepCode = N'NO_SUCH_STEP',
                 @ActivityID = @ActivityID OUTPUT, @AttemptNo = @AttemptNo OUTPUT, @Action = @Action OUTPUT;

            INSERT INTO @Results (TestName, Expected, Actual, Passed)
            VALUES (N'Unregistered step code throws', N'error 50010', N'no error', 0);
        END TRY
        BEGIN CATCH
            INSERT INTO @Results (TestName, Expected, Actual, Passed)
            VALUES (N'Unregistered step code throws', N'error 50010',
                    CONVERT(NVARCHAR(20), ERROR_NUMBER()),
                    CASE WHEN ERROR_NUMBER() = 50010 THEN 1 ELSE 0 END);
        END CATCH

        /* ---- 11. Run closes, outcome derived ------------------------ */
        EXEC etl.RunEnd @RunID = @RunID;

        SELECT @Txt = Outcome FROM etl.Run WHERE NodeID = @NodeID AND RunID = @RunID;
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'RunEnd derives Failed when a step never succeeded', N'Failed', ISNULL(@Txt, N'(none)'),
                CASE WHEN @Txt = N'Failed' THEN 1 ELSE 0 END);

        /* ---- 12. Reporting views all resolve ------------------------ */
        SELECT @Cnt = COUNT(*) FROM etl.vRunFailure WHERE NodeID = @NodeID AND RunID = @RunID;
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'vRunFailure reports the failed attempts', N'>=1', CONVERT(NVARCHAR(20), @Cnt),
                CASE WHEN @Cnt >= 1 THEN 1 ELSE 0 END);

        SELECT @Cnt = COUNT(*) FROM etl.vActivityTree WHERE NodeID = @NodeID AND RunID = @RunID;
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'vActivityTree resolves', N'>=1', CONVERT(NVARCHAR(20), @Cnt),
                CASE WHEN @Cnt >= 1 THEN 1 ELSE 0 END);

        SELECT @Cnt = COUNT(*) FROM etl.vRunHealth WHERE NodeID = @NodeID AND ProcessCode = N'FRAMEWORK_SELFTEST';
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'vRunHealth resolves', N'>=1', CONVERT(NVARCHAR(20), @Cnt),
                CASE WHEN @Cnt >= 1 THEN 1 ELSE 0 END);

        SELECT @Cnt = COUNT(*) FROM etl.vRunTimeline WHERE NodeID = @NodeID AND RunID = @RunID;
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'vRunTimeline resolves', N'>=1', CONVERT(NVARCHAR(20), @Cnt),
                CASE WHEN @Cnt >= 1 THEN 1 ELSE 0 END);

        SELECT @Cnt = COUNT(*) FROM etl.vStepHealth WHERE NodeID = @NodeID AND ProcessCode = N'FRAMEWORK_SELFTEST';
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'vStepHealth resolves', N'>=1', CONVERT(NVARCHAR(20), @Cnt),
                CASE WHEN @Cnt >= 1 THEN 1 ELSE 0 END);

        /* ---- 13. Terminal run rejects further steps ----------------- */
        EXEC etl.StepBegin @RunID = @RunID, @StepCode = N'SELFTEST_A',
             @ActivityID = @ActivityID OUTPUT, @AttemptNo = @AttemptNo OUTPUT, @Action = @Action OUTPUT;

        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'Terminal run rejects further steps', N'Exhausted', ISNULL(@Action, N'(null)'),
                CASE WHEN @Action = N'Exhausted' THEN 1 ELSE 0 END);

    END TRY
    BEGIN CATCH
        INSERT INTO @Results (TestName, Expected, Actual, Passed)
        VALUES (N'Self test raised an unexpected error', N'no error',
                CONCAT(N'[', ERROR_NUMBER(), N'] ', LEFT(ERROR_MESSAGE(), 150)), 0);
    END CATCH

    /* ---- Cleanup ---------------------------------------------------- */
    IF @KeepData = 0
    BEGIN
        BEGIN TRY
            DELETE m FROM etl.ActivityMetric AS m
            JOIN etl.Activity AS a ON a.ActivityID = m.ActivityID
            WHERE a.NodeID = @NodeID AND a.RunID = @RunID;

            DELETE e FROM etl.ActivityEvent AS e
            JOIN etl.Activity AS a ON a.ActivityID = e.ActivityID
            WHERE a.NodeID = @NodeID AND a.RunID = @RunID;

            DELETE FROM etl.Activity WHERE NodeID = @NodeID AND RunID = @RunID;
            DELETE FROM etl.Run      WHERE NodeID = @NodeID AND RunID = @RunID;
        END TRY
        BEGIN CATCH
            INSERT INTO @Results (TestName, Expected, Actual, Passed)
            VALUES (N'Self test cleanup', N'clean', LEFT(ERROR_MESSAGE(), 150), 0);
        END CATCH
    END

    /* ---- Report ----------------------------------------------------- */
    SELECT Seq, TestName, Expected, Actual,
           CASE WHEN Passed = 1 THEN N'PASS' ELSE N'FAIL' END AS Result
    FROM @Results
    ORDER BY Seq;

    DECLARE @Failed INT = (SELECT COUNT(*) FROM @Results WHERE Passed = 0);

    IF @Failed > 0
    BEGIN
        DECLARE @Msg NVARCHAR(200) = CONCAT(N'Framework self test failed: ', @Failed, N' assertion(s) did not pass.');
        THROW 50099, @Msg, 1;
    END

    PRINT 'Framework self test passed.';
    RETURN 0;
END
