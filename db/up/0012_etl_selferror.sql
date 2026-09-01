/* Where the logger records its own failures, since by definition it cannot
   log them normally. Deliberately minimal: no foreign keys and no constraints
   that could themselves fail. */

CREATE TABLE etl.SelfError (
    SelfErrorID   BIGINT IDENTITY(1,1) NOT NULL,
    OccurredAtUtc DATETIME2(3)   NOT NULL CONSTRAINT DF_SelfErr_At DEFAULT (SYSUTCDATETIME()),
    ProcName      NVARCHAR(200)  NULL,
    ErrorNumber   INT            NULL,
    ErrorMessage  NVARCHAR(4000) NULL,
    ContextText   NVARCHAR(4000) NULL,
    CONSTRAINT PK_SelfError PRIMARY KEY CLUSTERED (SelfErrorID)
);
