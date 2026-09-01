/* Is the logger itself healthy? Rows here mean logging degraded and work may
   have run unlogged (R2). An empty result is the expected state. */
CREATE OR ALTER VIEW etl.vSelfHealth
AS
SELECT
    CAST(e.OccurredAtUtc AS DATE) AS OccurredDate,
    e.ProcName,
    e.ErrorNumber,
    COUNT(*)                      AS ErrorCount,
    MAX(e.OccurredAtUtc)          AS LastOccurredAtUtc,
    MAX(e.ErrorMessage)           AS SampleMessage
FROM etl.SelfError AS e
GROUP BY CAST(e.OccurredAtUtc AS DATE), e.ProcName, e.ErrorNumber;
