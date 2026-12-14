SET NOCOUNT ON;

SELECT '01 PM and contract audit fields' AS ResultSet, o.name AS ObjectName, c.name AS ColumnName,
       TYPE_NAME(c.user_type_id) AS DataType
FROM sys.objects AS o JOIN sys.columns AS c ON c.object_id = o.object_id
WHERE o.schema_id = SCHEMA_ID('dbo')
  AND o.name IN ('bHQPM','bJCPM','bJCCO','bJCCM','bHQCO','vJCFT')
  AND (o.name IN ('bHQPM','bJCPM') OR c.name LIKE '%Company%' OR c.name LIKE '%Proj%'
       OR c.name LIKE '%PM%' OR c.name LIKE '%Created%' OR c.name LIKE '%CreatedBy%')
ORDER BY o.name, c.column_id;

SELECT DISTINCT x.OldJCCo, x.OldContract, x.NewJCCo, x.NewContract,
       j.ProjectMgr AS OldProjectMgr
INTO #FTSourcePM
FROM dbo.budCrossRefJCContract AS x
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = x.OldJCCo
    AND j.Contract COLLATE DATABASE_DEFAULT = x.OldContract
WHERE x.FT = 'Y';

SELECT DISTINCT TRY_CONVERT(int, [Old JCCo]) AS OldJCCo,
       TRY_CONVERT(int, [Old ProjectMgr]) AS OldProjectMgr,
       TRY_CONVERT(int, [New JCCo]) AS NewJCCo,
       TRY_CONVERT(int, [New ProjectMgr]) AS NewProjectMgr
INTO #FTPMMapping
FROM dbo.budCrossRefJCPM;

SELECT '02 PM cross-reference company and IDs' AS ResultSet, pm.OldJCCo, pm.NewJCCo,
       COUNT_BIG(*) AS MappedPMs,
       COUNT_BIG(CASE WHEN pm.NewProjectMgr IS NULL THEN 1 END) AS BlankNewPMs
FROM #FTPMMapping AS pm
WHERE EXISTS (SELECT 1 FROM #FTSourcePM AS src WHERE src.OldJCCo = pm.OldJCCo
              AND src.OldProjectMgr = pm.OldProjectMgr)
GROUP BY pm.OldJCCo, pm.NewJCCo ORDER BY pm.OldJCCo, pm.NewJCCo;

SELECT DISTINCT s.OldJCCo, s.NewJCCo, s.NewContract, s.OldProjectMgr
INTO #FTHistoricalPM
FROM #FTSourcePM AS s;

SELECT '03 Destination job slots by legacy PM' AS ResultSet, s.NewJCCo, s.NewContract,
       s.OldProjectMgr, COUNT_BIG(m.NewProjectMgr) AS SameCompanyPMMappings,
       MIN(m.NewProjectMgr) AS FirstMappedPM
FROM #FTHistoricalPM AS s
LEFT JOIN #FTPMMapping AS m ON m.OldJCCo = s.OldJCCo AND m.OldProjectMgr = s.OldProjectMgr
    AND m.NewJCCo = s.NewJCCo
GROUP BY s.NewJCCo, s.NewContract, s.OldProjectMgr ORDER BY s.NewJCCo, s.NewContract, s.OldProjectMgr;

SELECT '04 Imported contract templates' AS ResultSet, x.NewJCCo, x.NewContract,
       NULLIF(LTRIM(RTRIM(x.JBTemplate)), '') AS CrosswalkJBTemplate,
       COUNT_BIG(DISTINCT x.OldContract) AS OldContracts,
       COUNT_BIG(DISTINCT jbt.KeyID) AS MatchesInTargetCompany,
       COUNT_BIG(DISTINCT phase2.KeyID) AS SameNameMatchesInCompany230
FROM dbo.budCrossRefJCContract AS x
LEFT JOIN dbo.bJBTM AS jbt ON jbt.JBCo = x.NewJCCo AND jbt.Template = NULLIF(LTRIM(RTRIM(x.JBTemplate)), '')
LEFT JOIN dbo.bJBTM AS phase2 ON phase2.JBCo = 230 AND phase2.Template = NULLIF(LTRIM(RTRIM(x.JBTemplate)), '')
WHERE x.FT = 'Y'
GROUP BY x.NewJCCo, x.NewContract, NULLIF(LTRIM(RTRIM(x.JBTemplate)), '')
ORDER BY x.NewJCCo, x.NewContract, CrosswalkJBTemplate;

SELECT '05 Destination contract codes in other companies' AS ResultSet,
       c.JCCo, c.Contract, c.JBTemplate, c.DefaultBillType
FROM dbo.bJCCM AS c
WHERE EXISTS (SELECT 1 FROM dbo.budCrossRefJCContract AS x WHERE x.FT = 'Y' AND x.NewContract = c.Contract)
ORDER BY c.JCCo, c.Contract;

SELECT '06 Missing old contracts alternate-format check' AS ResultSet,
       COUNT_BIG(*) AS MissingInSource, COUNT_BIG(sourceFormat.AlternateContract) AS AlternateSourceFormat,
       COUNT_BIG(otherContract.OtherContract) AS SameCodeInOtherVistaCompanies
FROM dbo.budCrossRefJCContract AS x
OUTER APPLY (
    SELECT TOP (1) s.Contract AS AlternateContract
    FROM CV_Viewpoint_Source.dbo.bJCCM AS s
    WHERE s.JCCo = x.OldJCCo
      AND REPLACE(REPLACE(s.Contract, '.', ''), ' ', '') COLLATE DATABASE_DEFAULT =
          REPLACE(REPLACE(x.OldContract, '.', ''), ' ', '')
) AS sourceFormat
OUTER APPLY (
    SELECT TOP (1) s.Contract AS OtherContract
    FROM dbo.bJCCM AS s WHERE s.Contract = x.OldContract
) AS otherContract
WHERE x.FT = 'Y' AND NOT EXISTS (
    SELECT 1 FROM CV_Viewpoint_Source.dbo.bJCCM AS s
    WHERE s.JCCo = x.OldJCCo AND s.Contract COLLATE DATABASE_DEFAULT = x.OldContract
);
