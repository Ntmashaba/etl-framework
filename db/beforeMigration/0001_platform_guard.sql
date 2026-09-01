/* ------------------------------------------------------------------
   Platform guard. EveryTime script - runs on every grate execution.
   Refuses to deploy onto an unsupported engine before anything is
   created, rather than failing halfway through with a syntax error.
   ------------------------------------------------------------------ */
SET NOCOUNT ON;

DECLARE @EngineEdition INT   = CAST(SERVERPROPERTY('EngineEdition') AS INT);
DECLARE @MajorVersion  INT   = TRY_CAST(SERVERPROPERTY('ProductMajorVersion') AS INT);
DECLARE @Product       NVARCHAR(200) = CAST(SERVERPROPERTY('ProductVersion') AS NVARCHAR(200));

/*  EngineEdition: 5 = Azure SQL Database, 8 = Azure SQL Managed Instance.
    Both are evergreen and always above our floor.
    Everything else must be SQL Server 2016 (major version 13) or higher. */
IF @EngineEdition NOT IN (5, 8) AND (@MajorVersion IS NULL OR @MajorVersion < 13)
BEGIN
    DECLARE @Msg NVARCHAR(400) =
        N'ETL framework requires SQL Server 2016 (13.x) or later, or Azure SQL. Found version '
        + ISNULL(@Product, N'(unknown)') + N', EngineEdition ' + CAST(@EngineEdition AS NVARCHAR(10)) + N'.';
    THROW 50000, @Msg, 1;
END

PRINT 'Platform guard passed: EngineEdition ' + CAST(@EngineEdition AS VARCHAR(10)) + ', version ' + @Product;
