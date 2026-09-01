CREATE OR ALTER FUNCTION etl.GetSettingInt (@SettingKey NVARCHAR(100), @Default INT)
RETURNS INT
WITH SCHEMABINDING
AS
BEGIN
    RETURN ISNULL((SELECT TRY_CONVERT(INT, s.SettingValue)
                   FROM etlcfg.Setting AS s
                   WHERE s.SettingKey = @SettingKey), @Default);
END
