SET NOCOUNT ON;

SELECT '01 Crosswalk columns and keys' AS ResultSet, o.name AS ObjectName, c.name AS ColumnName,
       TYPE_NAME(c.user_type_id) AS DataType, c.is_nullable, d.definition AS DefaultDefinition,
       i.name AS UniqueIndex, ic.key_ordinal
FROM sys.objects AS o
JOIN sys.columns AS c ON c.object_id = o.object_id
LEFT JOIN sys.default_constraints AS d ON d.object_id = c.default_object_id
LEFT JOIN sys.indexes AS i ON i.object_id = o.object_id AND i.is_unique = 1
    AND EXISTS (SELECT 1 FROM sys.index_columns AS k WHERE k.object_id = i.object_id
        AND k.index_id = i.index_id AND k.column_id = c.column_id AND k.key_ordinal > 0)
LEFT JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
    AND ic.column_id = c.column_id AND ic.key_ordinal > 0
WHERE o.schema_id = SCHEMA_ID('dbo')
  AND o.name IN ('budCrossRefJCJobCP','udCrossRefJCJobCP','budCrossRefContracts','udCrossRefContracts')
ORDER BY o.name, c.column_id, i.name;

SELECT '02 Contract conversion type values' AS ResultSet,
       NULLIF(LTRIM(RTRIM(ConvType)), '') AS ConvType,
       OldJCCo, NewJCCo, COUNT_BIG(*) AS ContractRows
FROM dbo.budCrossRefContracts
GROUP BY NULLIF(LTRIM(RTRIM(ConvType)), ''), OldJCCo, NewJCCo
ORDER BY OldJCCo, NewJCCo, ConvType;

SELECT '03 Visible crosswalk definitions' AS ResultSet, o.name AS ObjectName,
       o.type_desc, m.definition AS Definition
FROM sys.sql_modules AS m
JOIN sys.objects AS o ON o.object_id = m.object_id
WHERE o.schema_id = SCHEMA_ID('dbo')
  AND (m.definition LIKE '%CrossRefJCJobCP%' OR m.definition LIKE '%CrossRefContracts%')
ORDER BY o.name;

SELECT '04 Vista UD metadata surfaces' AS ResultSet, o.name AS ObjectName, c.name AS ColumnName
FROM sys.objects AS o
JOIN sys.columns AS c ON c.object_id = o.object_id
WHERE o.schema_id = SCHEMA_ID('dbo')
  AND o.name IN ('bUDTH','bUDTC','vDDFIc','vDDCBc','vDDCIc','vDDMFc','bUDTCCombo')
ORDER BY o.name, c.column_id;
