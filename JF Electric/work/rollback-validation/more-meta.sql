SET NOCOUNT ON;
SELECT '01 Mobile ticket bridge' AS ResultSet,c.name AS ColumnName,TYPE_NAME(c.system_type_id) AS BaseType
FROM sys.columns AS c WHERE c.object_id = OBJECT_ID('dbo.HFFS_MobileFieldTicketIdMapping')
ORDER BY c.column_id;
SELECT '02 Numbered ticket columns' AS ResultSet,o.name AS ObjectName,c.name AS ColumnName
FROM sys.objects AS o JOIN sys.columns AS c ON o.object_id=c.object_id
WHERE o.schema_id=SCHEMA_ID('dbo') AND o.name IN ('bAPLB','bEMBF','bINIB','bJCCB','bJCPP','bPMMF','bPOIB','bPRTB','bRQRL','vPOItemLine','vPOPendingPurchaseOrderItem')
AND c.name IN ('FieldTicket','OldFieldTicket','JCCo','Co','PMCo') ORDER BY o.name,c.column_id;