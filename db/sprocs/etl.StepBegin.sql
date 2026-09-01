/* ==================================================================
   etl.StepBegin  -  THE GUARD

   Every step proc opens with this call and does nothing unless it
   returns @Action = 'Run'.

   @Action values:
     Run        proceed and do the work
     Skip       already succeeded for this run - return immediately
     Blocked    another execution holds the live attempt - return
     Exhausted  retry budget spent, or non-retryable and already failed

   Because of this, RESUME IS JUST RE-RUNNING THE PIPELINE FROM THE TOP.
   The first N activities return Skip in milliseconds and execution
   resumes at the first step that has not yet succeeded. There is no
   resume mode and no start-from-step-N parameter anywhere.

   R2 (logging never fails the caller) applies here with ONE deliberate
   exception: an unregistered step code is a development-time error and
   throws. The registry exists precisely so a typo fails at the call
   rather than silently logging a step nobody checks. R2 protects
   against infrastructure failure, not against a caller passing garbage.
   ================================================================== */
CREATE OR ALTER PROCEDURE etl.StepBegin
    @RunID            UNIQUEIDENTIFIER,
    @StepCode         NVARCHAR(100),
    @ParentActivityID BIGINT       = NULL,
    @ActivityID       BIGINT       = NULL OUTPUT,
    @AttemptNo        INT          = NULL OUTPUT,
    @Action           NVARCHAR(20) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    SET @ActivityID = NULL;
    SET @AttemptNo  = NULL;
    SET @Action     = NULL;

    BEGIN TRY
        DECLARE @NodeID     UNIQUEIDENTIFIER = etl.CurrentNodeID();
        DECLARE @ProcessID  INT;
        DECLARE @RunOutcome NVARCHAR(20);

        SELECT @ProcessID  = r.ProcessID,
               @RunOutcome = r.Outcome
        FROM   etl.Run AS r
        WHERE  r.NodeID = @NodeID
          AND  r.RunID  = @RunID;

        /* No run row on this node. Nothing to guard against and nowhere
           to log - treat as exhausted rather than running blind. */
        IF @ProcessID IS NULL
        BEGIN
            INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage, ContextText)
            VALUES (N'etl.StepBegin', NULL, N'No run row found for the supplied RunID on this node.',
                    CONCAT(N'RunID=', CONVERT(NVARCHAR(50), @RunID), N'; StepCode=', @StepCode));
            SET @Action = N'Exhausted';
            RETURN 0;
        END

        /* Run already terminal - a late or duplicate call. */
        IF @RunOutcome <> N'Started'
        BEGIN
            SET @Action = N'Exhausted';
            RETURN 0;
        END

        DECLARE @StepID       INT,
                @StepName     NVARCHAR(200),
                @MaxAttempts  INT,
                @IsRetryable  BIT,
                @StepIsActive BIT;

        SELECT @StepID       = s.StepID,
               @StepName     = s.StepName,
               @MaxAttempts  = s.MaxAttempts,
               @IsRetryable  = s.IsRetryable,
               @StepIsActive = s.IsActive
        FROM   etlcfg.Step AS s
        WHERE  s.ProcessID = @ProcessID
          AND  s.StepCode  = @StepCode;

        /* Deliberate exception to R2: fail loudly on an unknown step code. */
        IF @StepID IS NULL
        BEGIN
            DECLARE @UnknownMsg NVARCHAR(400) =
                CONCAT(N'Step code ''', @StepCode, N''' is not registered for process ID ',
                       @ProcessID, N'. Register it with etlcfg.RegisterStep before calling it.');
            THROW 50010, @UnknownMsg, 1;
        END

        /* Step deactivated in config - treat as a no-op, not a failure. */
        IF @StepIsActive = 0
        BEGIN
            SET @Action = N'Skip';
            RETURN 0;
        END

        /* ---- 1. Cheap common path: has it already succeeded? ---- */
        IF EXISTS (SELECT 1 FROM etl.Activity AS a
                   WHERE a.NodeID = @NodeID AND a.RunID = @RunID
                     AND a.StepID = @StepID AND a.Status = N'Succeeded')
        BEGIN
            SET @Action = N'Skip';
            RETURN 0;
        END

        /* ---- 2. Budgets ---- */
        DECLARE @FailedAttempts   INT,
                @TotalRunAttempts INT,
                @MaxTotalAttempts INT;

        SELECT @MaxTotalAttempts = p.MaxTotalAttempts
        FROM   etlcfg.Process AS p
        WHERE  p.ProcessID = @ProcessID;

        SELECT @FailedAttempts = COUNT(*)
        FROM   etl.Activity AS a
        WHERE  a.NodeID = @NodeID AND a.RunID = @RunID
          AND  a.StepID = @StepID AND a.Status IN (N'Failed', N'Abandoned');

        SELECT @TotalRunAttempts = COUNT(*)
        FROM   etl.Activity AS a
        WHERE  a.NodeID = @NodeID AND a.RunID = @RunID
          AND  a.StepID IS NOT NULL;

        IF @TotalRunAttempts >= @MaxTotalAttempts
        BEGIN
            SET @Action = N'Exhausted';
            RETURN 0;
        END

        /* A non-retryable step that has already failed will fail identically
           every time. Burning further attempts only delays the notification. */
        IF @FailedAttempts >= @MaxAttempts
           OR (@IsRetryable = 0 AND @FailedAttempts > 0)
        BEGIN
            SET @Action = N'Exhausted';
            RETURN 0;
        END

        /* ---- 3. Claim the attempt. The insert IS the check. ---- */
        SET @AttemptNo = (SELECT ISNULL(MAX(a.AttemptNo), 0) + 1
                          FROM etl.Activity AS a
                          WHERE a.NodeID = @NodeID AND a.RunID = @RunID AND a.StepID = @StepID);

        BEGIN TRY
            INSERT INTO etl.Activity
                (NodeID, RunID, ParentActivityID, StepID, ActivityTypeCode,
                 ActivityName, AttemptNo, StartedAtUtc, Status)
            VALUES
                (@NodeID, @RunID, @ParentActivityID, @StepID, N'STEP',
                 @StepName, @AttemptNo, SYSUTCDATETIME(), N'Started');

            SET @ActivityID = CONVERT(BIGINT, SCOPE_IDENTITY());
            SET @Action     = N'Run';
        END TRY
        BEGIN CATCH
            IF ERROR_NUMBER() IN (2601, 2627)
            BEGIN
                /* Lost the race. Which guard fired tells us what happened. */
                SET @ActivityID = NULL;
                SET @AttemptNo  = NULL;

                IF EXISTS (SELECT 1 FROM etl.Activity AS a
                           WHERE a.NodeID = @NodeID AND a.RunID = @RunID
                             AND a.StepID = @StepID AND a.Status = N'Succeeded')
                    SET @Action = N'Skip';
                ELSE
                    SET @Action = N'Blocked';
            END
            ELSE
                THROW;
        END CATCH

        RETURN 0;
    END TRY
    BEGIN CATCH
        /* Re-raise the one error the caller must see. */
        IF ERROR_NUMBER() = 50010
            THROW;

        /* R2: a broken logger costs observability, not availability.
           Degrade to running unlogged rather than stopping production. */
        BEGIN TRY
            INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage, ContextText)
            VALUES (N'etl.StepBegin', ERROR_NUMBER(), ERROR_MESSAGE(),
                    CONCAT(N'RunID=', CONVERT(NVARCHAR(50), @RunID), N'; StepCode=', @StepCode));
        END TRY
        BEGIN CATCH
            /* Even the self-error table is unavailable. Nothing left to do. */
        END CATCH

        SET @ActivityID = NULL;
        SET @AttemptNo  = NULL;
        SET @Action     = N'Run';
        RETURN 0;
    END CATCH
END
