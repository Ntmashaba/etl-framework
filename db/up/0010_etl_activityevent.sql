/* Point-in-time facts within an activity. */

CREATE TABLE etl.ActivityEvent (
    EventID     BIGINT IDENTITY(1,1) NOT NULL,
    ActivityID  BIGINT         NOT NULL,
    EventAtUtc  DATETIME2(3)   NOT NULL CONSTRAINT DF_Event_At DEFAULT (SYSUTCDATETIME()),
    Severity    NVARCHAR(20)   NOT NULL,  -- Debug | Info | Warning | Error
    EventCode   NVARCHAR(100)  NULL,
    Message     NVARCHAR(4000) NOT NULL,
    DetailJson  NVARCHAR(MAX)  NULL,
    CONSTRAINT PK_ActivityEvent  PRIMARY KEY CLUSTERED (EventID),
    CONSTRAINT FK_Event_Activity FOREIGN KEY (ActivityID) REFERENCES etl.Activity (ActivityID),
    CONSTRAINT CK_Event_Severity CHECK (Severity IN (N'Debug', N'Info', N'Warning', N'Error')),
    CONSTRAINT CK_Event_Detail   CHECK (DetailJson IS NULL OR ISJSON(DetailJson) = 1)
);
GO

CREATE INDEX IX_Event_Activity ON etl.ActivityEvent (ActivityID, EventAtUtc);
GO

CREATE INDEX IX_Event_Errors ON etl.ActivityEvent (EventAtUtc) WHERE Severity = N'Error';
