/* Lets the admin report group activities generically without the logger
   understanding any of them. Framework seeds defaults; client rows survive upgrade. */

CREATE TABLE etlcfg.ActivityType (
    ActivityTypeCode  NVARCHAR(50)  NOT NULL,
    DisplayName       NVARCHAR(200) NOT NULL,
    Category          NVARCHAR(50)  NOT NULL,
    IsFrameworkOwned  BIT           NOT NULL CONSTRAINT DF_ActType_Owned DEFAULT (0),
    CONSTRAINT PK_ActivityType PRIMARY KEY CLUSTERED (ActivityTypeCode)
);
