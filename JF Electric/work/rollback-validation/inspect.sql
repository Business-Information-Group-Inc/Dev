SET NOCOUNT ON;
SELECT '01 Inbound ticket or PO foreign keys' AS ResultSet,t.name AS ReferencedTable,
       o.name AS ReferencingTable, fk.name, fk.delete_referential_action_desc, p.name AS ReferencingColumn
FROM sys.foreign_keys AS fk JOIN sys.objects AS t ON t.object_id = fk.referenced_object_id
JOIN sys.objects AS o ON o.object_id = fk.parent_object_id
JOIN sys.foreign_key_columns AS fkc ON fkc.constraint_object_id = fk.object_id
JOIN sys.columns AS p ON p.object_id = fkc.parent_object_id AND p.column_id = fkc.parent_column_id
WHERE t.name IN ('vJCFT','vJCCMPO') ORDER BY t.name,o.name,fkc.constraint_column_id;
SELECT '02 Ticket and customer PO storage' AS ResultSet, o.name AS ObjectName, c.name AS ColumnName
FROM sys.objects AS o JOIN sys.columns AS c ON c.object_id = o.object_id
WHERE o.type = 'U' AND o.schema_id = SCHEMA_ID('dbo') AND (
  c.name IN ('FieldTicket','OldFieldTicket','JCFTKeyID','FieldTicketKeyID')
  OR (o.name IN ('bJBIN','bJBIL','vJCFT','vJCCMPO') AND (c.name LIKE '%PO%' OR c.name LIKE '%Contract%'))
)
ORDER BY o.name,c.column_id;
SELECT '03 Conversion artifacts currently on DNBY' AS ResultSet,
    COUNT_BIG(DISTINCT c.Contract) AS DestinationContracts,
    (SELECT COUNT_BIG(*) FROM dbo.vJCFT AS t WHERE t.Notes LIKE 'JF Electric Field Ticket load/%') AS PriorMigrationTickets,
    OBJECT_ID('dbo.JFFieldTicketLoadJournal','U') AS ExistingJournal
FROM dbo.bJCCM AS c WHERE EXISTS (
  SELECT 1 FROM dbo.budCrossRefJCContract AS x WHERE x.FT='Y' AND x.NewJCCo=c.JCCo AND x.NewContract=c.Contract);
