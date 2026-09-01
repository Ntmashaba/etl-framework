/* Framework-owned activity types. Idempotent: client-added rows are untouched. */
SET NOCOUNT ON;

;WITH Seed (ActivityTypeCode, DisplayName, Category) AS (
    SELECT N'RUN',       N'Run',              N'Framework'  UNION ALL
    SELECT N'STEP',      N'Step',             N'Framework'  UNION ALL
    SELECT N'SPAN',      N'Span',             N'Framework'  UNION ALL
    SELECT N'EXTRACT',   N'Extract',          N'Movement'   UNION ALL
    SELECT N'LOAD',      N'Load',             N'Movement'   UNION ALL
    SELECT N'TRANSFORM', N'Transform',        N'Processing' UNION ALL
    SELECT N'VALIDATE',  N'Validate',         N'Processing' UNION ALL
    SELECT N'EXPORT',    N'Export',           N'Movement'   UNION ALL
    SELECT N'NOTIFY',    N'Notify',           N'Egress'     UNION ALL
    SELECT N'HOUSEKEEP', N'Housekeeping',     N'Framework'
)
MERGE etlcfg.ActivityType AS tgt
USING Seed AS src ON src.ActivityTypeCode = tgt.ActivityTypeCode
WHEN MATCHED AND tgt.IsFrameworkOwned = 1 THEN
    UPDATE SET tgt.DisplayName = src.DisplayName, tgt.Category = src.Category
WHEN NOT MATCHED BY TARGET THEN
    INSERT (ActivityTypeCode, DisplayName, Category, IsFrameworkOwned)
    VALUES (src.ActivityTypeCode, src.DisplayName, src.Category, 1);
