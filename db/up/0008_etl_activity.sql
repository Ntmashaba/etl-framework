/* Everything below the run: step attempts and arbitrary nested spans.
   Self-referencing, so depth is unbounded - a proc can open a child span
   under the step that called it, and it is the same shape of row.

   One row per ATTEMPT. A row is only ever updated to close out the attempt
   it opened, so no previous attempt is ever overwritten. */

CREATE TABLE etl.Activity (
    ActivityID        BIGINT IDENTITY(1,1) NOT NULL,
    NodeID            UNIQUEIDENTIFIER NOT NULL,
    RunID             UNIQUEIDENTIFIER NOT NULL,
    ParentActivityID  BIGINT           NULL,
    StepID            INT              NULL,      -- NULL = ad-hoc span, not a registered step
    ActivityTypeCode  NVARCHAR(50)     NOT NULL,
    ActivityName      NVARCHAR(200)    NOT NULL,
    AttemptNo         INT              NOT NULL CONSTRAINT DF_Activity_Attempt DEFAULT (1),
    StartedAtUtc      DATETIME2(3)     NOT NULL,
    EndedAtUtc        DATETIME2(3)     NULL,
    Status            NVARCHAR(20)     NOT NULL,  -- Started | Succeeded | Failed | Abandoned | Skipped
    Message           NVARCHAR(2000)   NULL,
    DetailJson        NVARCHAR(MAX)    NULL,
    RowVer            ROWVERSION       NOT NULL,
    CONSTRAINT PK_Activity        PRIMARY KEY CLUSTERED (ActivityID),
    CONSTRAINT FK_Activity_Run    FOREIGN KEY (NodeID, RunID) REFERENCES etl.Run (NodeID, RunID),
    CONSTRAINT FK_Activity_Parent FOREIGN KEY (ParentActivityID) REFERENCES etl.Activity (ActivityID),
    CONSTRAINT FK_Activity_Step   FOREIGN KEY (StepID) REFERENCES etlcfg.Step (StepID),
    CONSTRAINT FK_Activity_Type   FOREIGN KEY (ActivityTypeCode) REFERENCES etlcfg.ActivityType (ActivityTypeCode),
    CONSTRAINT CK_Activity_Status CHECK (Status IN (N'Started', N'Succeeded', N'Failed', N'Abandoned', N'Skipped')),
    CONSTRAINT CK_Activity_Detail CHECK (DetailJson IS NULL OR ISJSON(DetailJson) = 1)
);
GO

CREATE INDEX IX_Activity_Run
    ON etl.Activity (NodeID, RunID, StepID, AttemptNo) INCLUDE (Status, StartedAtUtc, EndedAtUtc);
GO

CREATE INDEX IX_Activity_Parent
    ON etl.Activity (ParentActivityID) WHERE ParentActivityID IS NOT NULL;
