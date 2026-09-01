/* Recursive drill-down over ParentActivityID. Depth is unbounded, so this
   handles a proc that opened child spans under the step that called it.

   SortPath orders the tree correctly when sorted as a string; IndentedName
   is convenient for ad-hoc inspection in SSMS. */
CREATE OR ALTER VIEW etl.vActivityTree
AS
WITH Tree AS (
    SELECT
        a.ActivityID,
        a.NodeID,
        a.RunID,
        a.ParentActivityID,
        a.StepID,
        a.ActivityTypeCode,
        a.ActivityName,
        a.AttemptNo,
        a.Status,
        a.StartedAtUtc,
        a.EndedAtUtc,
        a.Message,
        0 AS Depth,
        CAST(RIGHT(REPLICATE('0', 12) + CAST(a.ActivityID AS VARCHAR(12)), 12) AS VARCHAR(400)) AS SortPath
    FROM etl.Activity AS a
    WHERE a.ParentActivityID IS NULL

    UNION ALL

    SELECT
        c.ActivityID,
        c.NodeID,
        c.RunID,
        c.ParentActivityID,
        c.StepID,
        c.ActivityTypeCode,
        c.ActivityName,
        c.AttemptNo,
        c.Status,
        c.StartedAtUtc,
        c.EndedAtUtc,
        c.Message,
        t.Depth + 1,
        CAST(t.SortPath + '/' + RIGHT(REPLICATE('0', 12) + CAST(c.ActivityID AS VARCHAR(12)), 12) AS VARCHAR(400))
    FROM etl.Activity AS c
    JOIN Tree AS t ON t.ActivityID = c.ParentActivityID
)
SELECT
    t.ActivityID,
    t.NodeID,
    t.RunID,
    t.ParentActivityID,
    t.Depth,
    t.SortPath,
    t.ActivityTypeCode,
    ty.Category          AS ActivityCategory,
    t.ActivityName,
    REPLICATE(N'    ', t.Depth) + t.ActivityName AS IndentedName,
    t.StepID,
    t.AttemptNo,
    t.Status,
    t.StartedAtUtc,
    t.EndedAtUtc,
    DATEDIFF(SECOND, t.StartedAtUtc, ISNULL(t.EndedAtUtc, SYSUTCDATETIME())) AS DurationSeconds,
    t.Message
FROM Tree AS t
LEFT JOIN etlcfg.ActivityType AS ty ON ty.ActivityTypeCode = t.ActivityTypeCode;
