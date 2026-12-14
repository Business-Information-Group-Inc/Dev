SET NOCOUNT ON;

SELECT '01 Cross-reference objects and fields' AS ResultSet, o.name AS ObjectName, o.type_desc,
       c.name AS ColumnName, TYPE_NAME(c.user_type_id) AS DataType
FROM sys.objects AS o
LEFT JOIN sys.columns AS c ON c.object_id = o.object_id
WHERE o.schema_id = SCHEMA_ID('dbo') AND o.type IN ('U','V')
  AND (o.name LIKE '%CrossRef%Contract%' OR o.name LIKE '%CrossRef%Job%'
       OR o.name LIKE '%CrossRef%FieldTicket%' OR o.name LIKE '%Convert%FieldTicket%')
ORDER BY o.name, c.column_id;

SELECT '02 Contract cross-reference values' AS ResultSet, OldJCCo, NewJCCo, 
       NULLIF(LTRIM(RTRIM(FT)), '') AS FieldTicketFlag,
       COUNT_BIG(*) AS ContractMappings,
       COUNT_BIG(DISTINCT NewContract) AS DestinationContracts,
       COUNT_BIG(CASE WHEN Description LIKE '%Field%Ticket%' OR Notes LIKE '%Field%Ticket%'
                      THEN 1 END) AS MentionsFieldTicket
FROM dbo.budCrossRefJCContract
GROUP BY OldJCCo, NewJCCo, NULLIF(LTRIM(RTRIM(FT)), '')
ORDER BY OldJCCo, NewJCCo, FieldTicketFlag;

SELECT '03 Contract cross-reference field metadata' AS ResultSet, c.TableName, c.ColumnName,
       c.Description, c.ComboType, c.StatusText, combo.DatabaseValue, combo.DisplayValue
FROM dbo.bUDTC AS c
LEFT JOIN dbo.vDDCIc AS combo ON combo.ComboType = c.ComboType
WHERE c.TableName LIKE '%CrossRef%Contract%'
ORDER BY c.ColumnName, combo.Seq;

SELECT '04 Phase map company coverage' AS ResultSet, OldJCCo, NewJCCo,
       COUNT_BIG(*) AS PhaseRows, COUNT_BIG(DISTINCT OldJob) AS SourceJobs,
       COUNT_BIG(DISTINCT NewJob) AS DestinationJobs
FROM dbo.budCrossRefJCJobCP
GROUP BY OldJCCo, NewJCCo ORDER BY OldJCCo, NewJCCo;

SELECT '05 Contract cross-reference audit activity' AS ResultSet, FieldName,
       MAX([DateTime]) AS LatestAudit, COUNT_BIG(*) AS RecentChanges
FROM dbo.HQMA
WHERE TableName IN ('budCrossRefContracts', 'budCrossRefJCContract')
  AND [DateTime] >= '20261209'
GROUP BY FieldName ORDER BY LatestAudit DESC;

SELECT '06 Legacy customer scope by contract map' AS ResultSet, s.Customer,
       NULLIF(LTRIM(RTRIM(x.FT)), '') AS FieldTicketFlag, x.NewJCCo,
       CASE WHEN x.KeyID IS NULL THEN 'NO CONTRACT MAP' ELSE 'CONTRACT MAP' END AS Mapping,
       COUNT_BIG(DISTINCT s.Contract) AS SourceContracts,
       COUNT_BIG(j.Job) AS LegacyJobs,
       COUNT_BIG(DISTINCT x.NewContract) AS DestinationContracts
FROM CV_Viewpoint_Source.dbo.bJCCM AS s
LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = s.JCCo AND j.Contract = s.Contract
LEFT JOIN dbo.budCrossRefJCContract AS x ON x.OldJCCo = s.JCCo
   AND x.OldContract = s.Contract COLLATE DATABASE_DEFAULT
WHERE s.JCCo = 1 AND s.Customer IN (1355,1356)
  AND s.ContractStatus = '1' AND s.DefaultBillType = 'T' AND s.udOwnerPO IS NOT NULL
GROUP BY s.Customer, NULLIF(LTRIM(RTRIM(x.FT)), ''), x.NewJCCo,
         CASE WHEN x.KeyID IS NULL THEN 'NO CONTRACT MAP' ELSE 'CONTRACT MAP' END
ORDER BY s.Customer, Mapping, x.NewJCCo, FieldTicketFlag;

SELECT '07 Company setup' AS ResultSet, h.HQCo, h.Name, c.JCCo, c.NextFieldTicket, c.ARCo
FROM dbo.bHQCO AS h
LEFT JOIN dbo.bJCCO AS c ON c.JCCo = h.HQCo
WHERE h.HQCo IN (1,130,140,230,240,330,340)
ORDER BY h.HQCo;
