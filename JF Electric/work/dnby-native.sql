SET NOCOUNT ON;

SELECT '01 Native object definitions' AS ResultSet, OBJECT_SCHEMA_NAME(o.object_id) AS SchemaName,
       o.name AS ObjectName, o.type_desc, sm.definition AS Definition
FROM sys.objects AS o
LEFT JOIN sys.sql_modules AS sm ON sm.object_id = o.object_id
WHERE o.schema_id = SCHEMA_ID('dbo')
  AND (o.name IN ('JCCD','JCFT','vJCFT','JCCMPO','vJCCMPO','JBIJ','JBID','JBTM','JBTMBillLineTickets',
                  'bspJBTandMInit','bspJBTandMAddJCTrans','bspJBJCCDInfo','bspJBJCCDDisplay','bspJBJCCDVal',
                  'bspJBTMJCDetailGridFill','bspJBTMJCDetailGridFillAll','btJCCDu','btJBIJd',
                  'vspJCCDChangeFieldTicket','vspJCContractCostList','vspJCFieldTicketChange',
                  'vspJBBillCheckFieldTicketCosts','vspJBBillDeleteFieldTicketCosts',
                  'vrvJCRatesUnbilledAnalysis','vrptJCFieldTicketStatus','bspJBInvoicePurge')
       OR o.name LIKE '%JCFT%' OR o.name LIKE '%JCCMPO%')
ORDER BY o.name;

SELECT '02 Focused columns' AS ResultSet, o.name AS ObjectName, c.name AS ColumnName,
       TYPE_NAME(c.user_type_id) AS DeclaredType, TYPE_NAME(c.system_type_id) AS BaseType,
       c.column_id, c.is_nullable, c.is_identity
FROM sys.objects AS o
JOIN sys.columns AS c ON c.object_id = o.object_id
WHERE o.schema_id = SCHEMA_ID('dbo')
  AND (o.name IN ('bJCCD','bJBID','bJBIJ','bJBIP','bJBTM','bJCCM','bJCJM','budCrossRefContracts')
       OR o.name LIKE '%JCFT%' OR o.name LIKE '%JCCMPO%')
ORDER BY o.name, c.column_id;

SELECT '03 Focused index keys' AS ResultSet, o.name AS ObjectName, i.name AS IndexName,
       i.is_primary_key, i.is_unique, i.has_filter, ic.key_ordinal, c.name AS ColumnName
FROM sys.objects AS o
JOIN sys.indexes AS i ON i.object_id = o.object_id
JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
JOIN sys.columns AS c ON c.object_id = o.object_id AND c.column_id = ic.column_id
WHERE o.schema_id = SCHEMA_ID('dbo') AND ic.key_ordinal > 0
  AND (o.name IN ('bJCCD','bJBID','bJBIJ','bJBIP','bJBTM','bJCCM','bJCJM','budCrossRefContracts')
       OR o.name LIKE '%JCFT%' OR o.name LIKE '%JCCMPO%')
ORDER BY o.name, i.name, ic.key_ordinal;

SELECT '04 Cost states and ticket references' AS ResultSet, c.JCCo, c.Job, c.JBBillStatus,
       CASE WHEN c.JBBillMonth IS NULL THEN 0 ELSE 1 END AS HasBillMonth,
       CASE WHEN c.JBBillNumber IS NULL THEN 0 ELSE 1 END AS HasBillNumber,
       CASE WHEN c.JCFTKeyID IS NULL THEN 0 ELSE 1 END AS HasJCFTKeyID, COUNT_BIG(*) AS CostRows
FROM dbo.bJCCD AS c
WHERE c.JCCo = 130 AND c.Job IN ('2000000.01','2000000.02')
GROUP BY c.JCCo, c.Job, c.JBBillStatus,
         CASE WHEN c.JBBillMonth IS NULL THEN 0 ELSE 1 END,
         CASE WHEN c.JBBillNumber IS NULL THEN 0 ELSE 1 END,
         CASE WHEN c.JCFTKeyID IS NULL THEN 0 ELSE 1 END;

SELECT '05 Company and contract map inventory' AS ResultSet, x.ConvType, x.OldJCCo, x.NewJCCo,
       COUNT_BIG(*) AS MapRows, COUNT_BIG(DISTINCT x.NewContract) AS TargetContracts
FROM dbo.budCrossRefContracts AS x
GROUP BY x.ConvType, x.OldJCCo, x.NewJCCo ORDER BY x.OldJCCo, x.NewJCCo, x.ConvType;
