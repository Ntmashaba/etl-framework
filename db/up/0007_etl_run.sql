/* One row per (node, run). A run that spans three databases writes three rows
   under the SAME RunID with different NodeIDs - the run key is shared, the row
   is not. The node where the orchestrator started the run has IsOrigin = 1. */

CREATE TABLE etl.Run (
    NodeID             UNIQUEIDENTIFIER NOT NULL,
    RunID              UNIQUEIDENTIFIER NOT NULL,
    RunSeq             BIGINT IDENTITY(1,1) NOT NULL,
    ProcessID          INT              NOT NULL,
    ParentRunID        UNIQUEIDENTIFIER NULL,
    IsOrigin           BIT              NOT NULL CONSTRAINT DF_Run_Origin DEFAULT (1),
    OrchestratorType   NVARCHAR(50)     NOT NULL,   -- ADF | SSIS | AGENT | MANUAL | OTHER
    OrchestratorRunRef NVARCHAR(200)    NULL,       -- ADF pipeline run id / SSIS execution id / Agent job history id
    TriggeredBy        NVARCHAR(128)    NULL,
    StartedAtUtc       DATETIME2(3)     NOT NULL,
    EndedAtUtc         DATETIME2(3)     NULL,
    Outcome            NVARCHAR(20)     NOT NULL,   -- Started | Succeeded | Failed | Abandoned
    Message            NVARCHAR(2000)   NULL,
    ContextJson        NVARCHAR(MAX)    NULL,
    FrameworkVersion   NVARCHAR(20)     NULL,
    ContractVersion    NVARCHAR(20)     NULL,
    RowVer             ROWVERSION       NOT NULL,
    CONSTRAINT PK_Run         PRIMARY KEY NONCLUSTERED (NodeID, RunID),
    CONSTRAINT FK_Run_Process FOREIGN KEY (ProcessID) REFERENCES etlcfg.Process (ProcessID),
    CONSTRAINT CK_Run_Outcome CHECK (Outcome IN (N'Started', N'Succeeded', N'Failed', N'Abandoned')),
    CONSTRAINT CK_Run_Context CHECK (ContextJson IS NULL OR ISJSON(ContextJson) = 1)
);
GO

/* Clustered on the identity, not the GUID - clustering on a random GUID
   fragments the table badly. */
CREATE UNIQUE CLUSTERED INDEX CX_Run_Seq
    ON etl.Run (RunSeq);
GO

CREATE INDEX IX_Run_Process_Started
    ON etl.Run (ProcessID, StartedAtUtc DESC) INCLUDE (Outcome, EndedAtUtc);
GO

CREATE INDEX IX_Run_Open
    ON etl.Run (StartedAtUtc) INCLUDE (ProcessID, RunID, NodeID)
    WHERE Outcome = N'Started';
