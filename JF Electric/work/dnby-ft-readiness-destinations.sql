SET NOCOUNT ON;

SELECT x.KeyID AS CrosswalkKey, x.OldJCCo, x.OldContract, x.OldCustomer, x.NewJCCo, x.NewContract,
       NULLIF(LTRIM(RTRIM(x.JBTemplate)), '') AS MapJBTemplate, x.DefaultBillType AS MapBillType,
       NULLIF(LTRIM(RTRIM(x.CustRef)), '') AS MapCustRef,
       s.KeyID AS SourceContractKey, s.Customer AS SourceCustomer,
       s.ContractStatus AS SourceStatus, s.DefaultBillType AS SourceBillType,
       NULLIF(LTRIM(RTRIM(s.udOwnerPO)), '') COLLATE DATABASE_DEFAULT AS LegacyPO,
       CASE WHEN s.udOwnerPO IS NOT NULL THEN 1 ELSE 0 END AS SourcePONonNull
INTO #FTReadyContract
FROM dbo.budCrossRefJCContract AS x
LEFT JOIN CV_Viewpoint_Source.dbo.bJCCM AS s ON s.JCCo = x.OldJCCo
     AND s.Contract COLLATE DATABASE_DEFAULT = x.OldContract
WHERE x.FT = 'Y';

SELECT '01 Flagged contract scope' AS ResultSet, OldJCCo, OldCustomer, SourceCustomer,
       CASE WHEN SourceContractKey IS NULL THEN 'MISSING SOURCE CONTRACT'
            WHEN SourceStatus = '1' AND SourceBillType = 'T' AND SourcePONonNull = 1
                THEN 'OPEN TM WITH NON-NULL PO'
            ELSE 'OUTSIDE OVERVIEW SAMPLE FILTER' END AS SourceScope,
       COUNT_BIG(*) AS FlaggedRows, COUNT_BIG(DISTINCT OldContract) AS LegacyContracts,
       COUNT_BIG(DISTINCT NewContract) AS DestinationContracts,
       COUNT_BIG(CASE WHEN LegacyPO IS NULL THEN 1 END) AS BlankLegacyPO,
       COUNT_BIG(CASE WHEN MapCustRef IS NOT NULL THEN 1 END) AS PopulatedCustRef,
       COUNT_BIG(CASE WHEN LegacyPO = MapCustRef THEN 1 END) AS LegacyPOMatchesCustRef
FROM #FTReadyContract
GROUP BY OldJCCo, OldCustomer, SourceCustomer,
         CASE WHEN SourceContractKey IS NULL THEN 'MISSING SOURCE CONTRACT'
              WHEN SourceStatus = '1' AND SourceBillType = 'T' AND SourcePONonNull = 1
                  THEN 'OPEN TM WITH NON-NULL PO'
              ELSE 'OUTSIDE OVERVIEW SAMPLE FILTER' END
ORDER BY OldJCCo, OldCustomer, SourceCustomer, SourceScope;

SELECT '02 Contract mapping exceptions' AS ResultSet, OldJCCo, OldContract,
       COUNT_BIG(*) AS FlaggedRows, COUNT_BIG(DISTINCT NewContract) AS DestinationContracts
FROM #FTReadyContract GROUP BY OldJCCo, OldContract HAVING COUNT_BIG(*) > 1
ORDER BY OldJCCo, OldContract;

SELECT '03 Flagged outside original SQL filter' AS ResultSet, SourceCustomer, SourceStatus, SourceBillType,
       CASE WHEN LegacyPO IS NULL THEN 'NO USABLE PO' ELSE 'PO PRESENT' END AS LegacyPOState,
       COUNT_BIG(*) AS FlaggedContracts
FROM #FTReadyContract
WHERE SourceContractKey IS NOT NULL
  AND (SourceStatus <> '1' OR SourceBillType <> 'T' OR SourcePONonNull = 0
       OR SourceCustomer NOT IN (1355,1356))
GROUP BY SourceCustomer, SourceStatus, SourceBillType,
         CASE WHEN LegacyPO IS NULL THEN 'NO USABLE PO' ELSE 'PO PRESENT' END
ORDER BY SourceCustomer, SourceStatus, SourceBillType, LegacyPOState;

SELECT s.OldJCCo, s.OldContract, s.NewJCCo, s.NewContract,
       j.Job COLLATE DATABASE_DEFAULT AS OldJob, j.ProjectMgr AS LegacyPM
INTO #FTReadyJob
FROM #FTReadyContract AS s
LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = s.OldJCCo
     AND j.Contract COLLATE DATABASE_DEFAULT = s.OldContract;

;WITH Contracts AS (
    SELECT NewJCCo, NewContract, COUNT_BIG(*) AS SourceContracts,
           COUNT_BIG(DISTINCT LegacyPO) AS DistinctLegacyPOs,
           COUNT_BIG(DISTINCT MapJBTemplate) AS MapTemplateCount,
           MIN(MapJBTemplate) AS FirstMapTemplate,
           COUNT_BIG(CASE WHEN LegacyPO IS NULL THEN 1 END) AS SourceContractsWithBlankPO
    FROM #FTReadyContract GROUP BY NewJCCo, NewContract
), Jobs AS (
    SELECT NewJCCo, NewContract, COUNT_BIG(OldJob) AS SourceJobs,
           COUNT_BIG(DISTINCT LegacyPM) AS LegacyPMs,
           COUNT_BIG(CASE WHEN OldJob IS NOT NULL AND LegacyPM IS NULL THEN 1 END) AS JobsWithNoLegacyPM
    FROM #FTReadyJob GROUP BY NewJCCo, NewContract
), MissingPO AS (
    SELECT s.NewJCCo, s.NewContract, COUNT_BIG(DISTINCT s.LegacyPO) AS MissingLegacyPOs,
           COUNT_BIG(*) AS SourceContractsWithUnmatchedPO
    FROM #FTReadyContract AS s
    WHERE s.LegacyPO IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dbo.vJCCMPO AS p
                      WHERE p.JCCo = s.NewJCCo AND p.Contract = s.NewContract AND p.CustomerPO = s.LegacyPO)
    GROUP BY s.NewJCCo, s.NewContract
)
SELECT '04 Destination contract job ticket and PO readiness' AS ResultSet, s.NewJCCo, s.NewContract,
       s.SourceContracts, jobs.SourceJobs, jobs.LegacyPMs, jobs.JobsWithNoLegacyPM,
       d.KeyID AS DestinationContractKey, d.ContractStatus AS DestinationContractStatus,
       d.DefaultBillType AS DestinationBillType, d.JBTemplate AS DestinationJBTemplate,
       s.MapTemplateCount, s.FirstMapTemplate, s.DistinctLegacyPOs, s.SourceContractsWithBlankPO,
       ISNULL(m.MissingLegacyPOs,0) AS MissingLegacyPOs,
       ISNULL(m.SourceContractsWithUnmatchedPO,0) AS SourceContractsWithUnmatchedPO,
       targetJobs.TargetJobs, targetJobs.TargetPMs, targetPOs.TargetPOs, tickets.ExistingTickets
FROM Contracts AS s
LEFT JOIN Jobs AS jobs ON jobs.NewJCCo = s.NewJCCo AND jobs.NewContract = s.NewContract
LEFT JOIN MissingPO AS m ON m.NewJCCo = s.NewJCCo AND m.NewContract = s.NewContract
LEFT JOIN dbo.bJCCM AS d ON d.JCCo = s.NewJCCo AND d.Contract = s.NewContract
OUTER APPLY (
    SELECT COUNT_BIG(*) AS TargetJobs, COUNT_BIG(DISTINCT j.ProjectMgr) AS TargetPMs
    FROM dbo.bJCJM AS j WHERE j.JCCo = s.NewJCCo AND j.Contract = s.NewContract
) AS targetJobs
OUTER APPLY (
    SELECT COUNT_BIG(*) AS TargetPOs FROM dbo.vJCCMPO AS p
    WHERE p.JCCo = s.NewJCCo AND p.Contract = s.NewContract
) AS targetPOs
OUTER APPLY (
    SELECT COUNT_BIG(*) AS ExistingTickets FROM dbo.vJCFT AS t
    WHERE t.JCCo = s.NewJCCo AND t.Contract = s.NewContract
) AS tickets
ORDER BY s.NewJCCo, s.NewContract;

SELECT DISTINCT m.OldJCCo, m.OldJob, m.NewJCCo, m.NewContract, m.NewJob
INTO #FTReadyJobMap
FROM dbo.budCrossRefJCJobCP AS cp
CROSS APPLY (VALUES (
    TRY_CONVERT(int, NULLIF(LTRIM(RTRIM(cp.OldJCCo)), '')), NULLIF(LTRIM(RTRIM(cp.OldJob)), ''),
    TRY_CONVERT(int, NULLIF(LTRIM(RTRIM(cp.NewJCCo)), '')), NULLIF(LTRIM(RTRIM(cp.NewContract)), ''),
    NULLIF(LTRIM(RTRIM(cp.NewJob)), '')
)) AS m (OldJCCo, OldJob, NewJCCo, NewContract, NewJob)
WHERE EXISTS (
    SELECT 1 FROM #FTReadyJob AS s WHERE s.OldJCCo = m.OldJCCo AND s.OldJob = m.OldJob
);

;WITH Mapping AS (
    SELECT s.OldJCCo, s.OldJob, s.NewJCCo AS ContractCompany, s.NewContract,
           COUNT_BIG(cp.OldJob) AS JobMapTuples, COUNT_BIG(j.KeyID) AS ExactCompanyContractJobMatches,
           MIN(cp.NewJCCo) AS FirstMappedCompany, MAX(cp.NewJCCo) AS LastMappedCompany
    FROM #FTReadyJob AS s
    LEFT JOIN #FTReadyJobMap AS cp ON cp.OldJCCo = s.OldJCCo AND cp.OldJob = s.OldJob
    LEFT JOIN dbo.bJCJM AS j ON j.JCCo = s.NewJCCo AND j.Contract = s.NewContract
         AND j.JCCo = cp.NewJCCo AND j.Contract = cp.NewContract AND j.Job = cp.NewJob
    WHERE s.OldJob IS NOT NULL
    GROUP BY s.OldJCCo, s.OldJob, s.NewJCCo, s.NewContract
)
SELECT '05 Job cross-reference resolution' AS ResultSet, ContractCompany, FirstMappedCompany, LastMappedCompany,
       COUNT_BIG(*) AS LegacyJobs, COUNT_BIG(CASE WHEN JobMapTuples = 0 THEN 1 END) AS JobsWithoutMap,
       COUNT_BIG(CASE WHEN JobMapTuples = 1 THEN 1 END) AS JobsWithOneMap,
       COUNT_BIG(CASE WHEN JobMapTuples > 1 THEN 1 END) AS JobsWithMultipleMaps,
       COUNT_BIG(CASE WHEN ExactCompanyContractJobMatches = 1 THEN 1 END) AS ExactJobMatches
FROM Mapping
GROUP BY ContractCompany, FirstMappedCompany, LastMappedCompany
ORDER BY ContractCompany, FirstMappedCompany, LastMappedCompany;

SELECT '06 Legacy job availability' AS ResultSet,
       COUNT_BIG(OldJob) AS LegacyJobs, COUNT_BIG(DISTINCT OldContract) AS LegacyContracts,
       COUNT_BIG(CASE WHEN OldJob IS NULL THEN 1 END) AS ContractsWithoutSourceJobs
FROM #FTReadyJob;

SELECT '07 Conversion objects and relevant native fields' AS ResultSet, o.name AS ObjectName, o.type_desc,
       c.name AS ColumnName, TYPE_NAME(c.user_type_id) AS DataType
FROM sys.objects AS o
LEFT JOIN sys.columns AS c ON c.object_id = o.object_id
WHERE o.type IN ('U','V') AND o.schema_id = SCHEMA_ID('dbo')
  AND ((o.name LIKE '%CrossRef%' AND o.name NOT LIKE '%CrossRefJCContract%' AND o.name NOT LIKE '%CrossRefJCJobCP%')
       OR (o.name IN ('bJCJM','bJCCM','bJCCD','bHQPM','bJCPM','HQPM','vJCFT','vJCCMPO','bJBIN','bJCCO')
          AND (c.name LIKE '%PM%' OR c.name LIKE '%KeyID%' OR c.name LIKE '%JBBill%'
               OR c.name LIKE '%FieldTicket%' OR c.name LIKE '%Trans%' OR c.name IN ('TicketJob','CustomerPO','Invoice'))))
ORDER BY o.name, c.column_id;
