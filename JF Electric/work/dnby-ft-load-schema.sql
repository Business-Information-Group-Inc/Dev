SET NOCOUNT ON;

SELECT '01 Load column definitions' AS ResultSet, o.name AS ObjectName, c.name AS ColumnName,
       TYPE_NAME(c.user_type_id) AS DeclaredType, TYPE_NAME(c.system_type_id) AS BaseType,
       c.max_length, c.is_nullable, c.is_identity, c.is_computed, d.definition AS DefaultDefinition
FROM sys.objects AS o
JOIN sys.columns AS c ON c.object_id = o.object_id
LEFT JOIN sys.default_constraints AS d ON d.object_id = c.default_object_id
WHERE o.schema_id = SCHEMA_ID('dbo')
  AND (o.name IN ('vJCFT','vJCCMPO','bJCJP','bJCCI','vJCFT','btJCCDu')
       OR o.name = 'bJCCO' AND c.name IN ('JCCo','NextFieldTicket')
       OR o.name = 'bJCCD' AND c.name IN ('KeyID','JCCo','Job','Phase','PhaseGroup','CostType','Mth','CostTrans','ActualCost','ActualHours','ActualUnits','Source','JCFTKeyID')
       OR o.name = 'bJBIN' AND c.name IN ('JBCo','BillMonth','BillNumber','Contract','ARTrans','BillType'))
ORDER BY o.name,c.column_id;

SELECT '02 Ticket and PO native references' AS ResultSet, o.name AS ObjectName, o.type_desc, m.definition
FROM sys.objects AS o
JOIN sys.sql_modules AS m ON m.object_id = o.object_id
WHERE o.schema_id = SCHEMA_ID('dbo') AND
      (o.name LIKE '%JCFT%' OR o.name LIKE '%JCCMPO%' OR o.name LIKE '%FieldTicket%')
ORDER BY o.name;

SELECT '03 TVP anchors' AS ResultSet, SCHEMA_NAME(t.schema_id) AS TypeSchema, t.name AS TypeName,
       c.name AS ColumnName, TYPE_NAME(c.user_type_id) AS ColumnType
FROM sys.table_types AS t
JOIN sys.columns AS c ON c.object_id = t.type_table_object_id
WHERE t.name = 'tvpBigIntValues';
