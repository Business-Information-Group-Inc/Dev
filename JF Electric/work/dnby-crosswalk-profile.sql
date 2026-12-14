SET NOCOUNT ON;

SELECT '01 ConvType Vista metadata' AS ResultSet, c.TableName, h.FormName, c.ColumnName,
       c.Description, c.ControlType, c.OptionButtons, c.ComboType, c.StatusText,
       combo.DatabaseValue, combo.DisplayValue
FROM dbo.bUDTC AS c
LEFT JOIN dbo.bUDTH AS h ON h.TableName = c.TableName
LEFT JOIN dbo.vDDCIc AS combo ON combo.ComboType = c.ComboType
WHERE c.TableName LIKE '%CrossRefContracts%' AND c.ColumnName = 'ConvType';

SELECT '02 Job-phase crosswalk company coverage' AS ResultSet, OldJCCo, NewJCCo,
       COUNT_BIG(*) AS PhaseRows, COUNT_BIG(DISTINCT OldJob) AS SourceJobs,
       COUNT_BIG(DISTINCT NewJob) AS DestinationJobs
FROM dbo.budCrossRefJCJobCP
GROUP BY OldJCCo, NewJCCo ORDER BY OldJCCo, NewJCCo;

SELECT '03 Historical ConvType values in DNBY audit' AS ResultSet,
       CONVERT(varchar(128), OldValue) AS PriorValue,
       CONVERT(varchar(128), NewValue) AS ResultingValue,
       COUNT_BIG(*) AS Changes, MAX([DateTime]) AS LatestChange
FROM dbo.HQMA
WHERE TableName = 'budCrossRefContracts' AND FieldName IN ('[ConvType]', 'ConvType')
GROUP BY CONVERT(varchar(128), OldValue), CONVERT(varchar(128), NewValue);
