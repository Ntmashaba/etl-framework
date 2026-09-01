/* Name/value pairs against an activity. The logger never knows what any of
   them mean, which is exactly why reconciliation numbers fall out for free. */

CREATE TABLE etl.ActivityMetric (
    ActivityID   BIGINT         NOT NULL,
    MetricCode   NVARCHAR(100)  NOT NULL,
    MetricValue  DECIMAL(38,10) NULL,
    MetricText   NVARCHAR(400)  NULL,
    RecordedAtUtc DATETIME2(3)  NOT NULL CONSTRAINT DF_Metric_At DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ActivityMetric  PRIMARY KEY CLUSTERED (ActivityID, MetricCode),
    CONSTRAINT FK_Metric_Activity FOREIGN KEY (ActivityID) REFERENCES etl.Activity (ActivityID)
);
