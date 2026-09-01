/* Batched retention purge. Children first, then activities, then runs.
   Only ever removes terminal runs - an in-flight run is never purged
   regardless of age. */
CREATE OR ALTER PROCEDURE etl.PurgeLog
    @RetainDays  INT = NULL,        -- NULL = use the RetentionDays setting (default 180)
    @BatchSize   INT = 5000,
    @MaxBatches  INT = 200,
    @RunsDeleted INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @RunsDeleted = 0;

    BEGIN TRY
        DECLARE @Retain INT = ISNULL(@RetainDays, etl.GetSettingInt(N'RetentionDays', 180));
        DECLARE @Cutoff DATETIME2(3) = DATEADD(DAY, -@Retain, SYSUTCDATETIME());
        DECLARE @NodeID UNIQUEIDENTIFIER = etl.CurrentNodeID();
        DECLARE @Batch  INT = 0;

        WHILE @Batch < @MaxBatches
        BEGIN
            DECLARE @Doomed TABLE (RunID UNIQUEIDENTIFIER PRIMARY KEY);
            DELETE FROM @Doomed;

            INSERT INTO @Doomed (RunID)
            SELECT TOP (@BatchSize) r.RunID
            FROM   etl.Run AS r
            WHERE  r.NodeID  = @NodeID
              AND  r.Outcome <> N'Started'
              AND  r.EndedAtUtc < @Cutoff;

            IF NOT EXISTS (SELECT 1 FROM @Doomed)
                BREAK;

            DELETE m
            FROM etl.ActivityMetric AS m
            JOIN etl.Activity AS a ON a.ActivityID = m.ActivityID
            JOIN @Doomed AS d ON d.RunID = a.RunID
            WHERE a.NodeID = @NodeID;

            DELETE e
            FROM etl.ActivityEvent AS e
            JOIN etl.Activity AS a ON a.ActivityID = e.ActivityID
            JOIN @Doomed AS d ON d.RunID = a.RunID
            WHERE a.NodeID = @NodeID;

            /* Children before parents - the self-referencing FK requires it. */
            WHILE 1 = 1
            BEGIN
                DELETE a
                FROM etl.Activity AS a
                JOIN @Doomed AS d ON d.RunID = a.RunID
                WHERE a.NodeID = @NodeID
                  AND NOT EXISTS (SELECT 1 FROM etl.Activity AS c WHERE c.ParentActivityID = a.ActivityID);

                IF @@ROWCOUNT = 0 BREAK;
            END

            DELETE r
            FROM etl.Run AS r
            JOIN @Doomed AS d ON d.RunID = r.RunID
            WHERE r.NodeID = @NodeID;

            SET @RunsDeleted = @RunsDeleted + @@ROWCOUNT;
            SET @Batch = @Batch + 1;
        END

        RETURN 0;
    END TRY
    BEGIN CATCH
        INSERT INTO etl.SelfError (ProcName, ErrorNumber, ErrorMessage)
        VALUES (N'etl.PurgeLog', ERROR_NUMBER(), ERROR_MESSAGE());
        RETURN 0;
    END CATCH
END
