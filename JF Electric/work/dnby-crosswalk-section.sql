/* 5. Optional legacy crosswalk coverage for the Overview's non-null PO scope.
      budCrossRefJCJobCP is at phase granularity. Collapse identical job
      destinations before checking for ambiguity. Treat the contract mapping
      and its ConvType as independent evidence. A company mismatch can reflect
      different data passes. Review it without translating the company number.
*/

IF @ShowLegacyCrosswalk = 1
BEGIN
    IF OBJECT_ID(N'CV_Viewpoint_Source.dbo.bJCCM','U') IS NOT NULL
       AND OBJECT_ID(N'CV_Viewpoint_Source.dbo.bJCJM','U') IS NOT NULL
       AND COL_LENGTH(N'CV_Viewpoint_Source.dbo.bJCCM','udOwnerPO') IS NOT NULL
       AND OBJECT_ID(N'dbo.budCrossRefJCJobCP','U') IS NOT NULL
       AND OBJECT_ID(N'dbo.budCrossRefContracts','U') IS NOT NULL
    BEGIN
        EXEC sys.sp_executesql N'
            SELECT cm.Customer, cm.JCCo AS OldJCCo, cm.Contract COLLATE DATABASE_DEFAULT AS OldContract,
                   j.Job COLLATE DATABASE_DEFAULT AS OldJob,
                   x.KeyID AS ContractMapKeyID, NULLIF(LTRIM(RTRIM(x.ConvType)), '''') AS ConvType,
                   x.NewJCCo AS ContractMapJCCo, x.NewContract AS ContractMapContract,
                   dest.KeyID AS ContractMapTargetKeyID
            INTO #FTDNBYLegacyScope
            FROM CV_Viewpoint_Source.dbo.bJCCM AS cm
            LEFT JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
            LEFT JOIN dbo.budCrossRefContracts AS x ON x.OldJCCo = cm.JCCo
                AND x.OldContract = cm.Contract COLLATE DATABASE_DEFAULT
            LEFT JOIN dbo.bJCCM AS dest ON dest.JCCo = x.NewJCCo AND dest.Contract = x.NewContract
            WHERE cm.JCCo = 1 AND cm.Customer IN (1355,1356) AND cm.ContractStatus = ''1''
              AND cm.DefaultBillType = ''T'' AND cm.udOwnerPO IS NOT NULL;

            SELECT DISTINCT keys.OldJCCo, keys.OldJob, keys.NewJCCo, keys.NewContract, keys.NewJob
            INTO #FTDNBYDistinctJobMap
            FROM dbo.budCrossRefJCJobCP AS cp
            CROSS APPLY (VALUES (
                TRY_CONVERT(int, NULLIF(LTRIM(RTRIM(cp.OldJCCo)), '''')),
                NULLIF(LTRIM(RTRIM(cp.OldJob)), ''''),
                TRY_CONVERT(int, NULLIF(LTRIM(RTRIM(cp.NewJCCo)), '''')),
                NULLIF(LTRIM(RTRIM(cp.NewContract)), ''''),
                NULLIF(LTRIM(RTRIM(cp.NewJob)), '''')
            )) AS keys(OldJCCo, OldJob, NewJCCo, NewContract, NewJob)
            WHERE EXISTS (SELECT 1 FROM #FTDNBYLegacyScope AS scopeJob
                          WHERE scopeJob.OldJCCo = keys.OldJCCo AND scopeJob.OldJob = keys.OldJob);

            ;WITH JobMap AS (
                SELECT m.OldJCCo, m.OldJob, COUNT_BIG(*) AS MapTuples,
                       COUNT_BIG(CASE WHEN m.NewJCCo IS NOT NULL AND m.NewContract IS NOT NULL
                                      AND m.NewJob IS NOT NULL THEN 1 END) AS CompleteDestinations,
                       COUNT_BIG(j.KeyID) AS ExistingTargetJobs,
                       MAX(CASE WHEN m.NewJob IS NOT NULL AND m.NewContract IS NOT NULL THEN m.NewJCCo END) AS NewJCCo,
                       MAX(CASE WHEN m.NewJCCo IS NOT NULL AND m.NewJob IS NOT NULL THEN m.NewContract END) AS NewContract,
                       MAX(CASE WHEN m.NewJCCo IS NOT NULL AND m.NewContract IS NOT NULL THEN m.NewJob END) AS NewJob
                FROM #FTDNBYDistinctJobMap AS m
                LEFT JOIN dbo.bJCJM AS j
                    ON j.JCCo = m.NewJCCo AND j.Contract = m.NewContract AND j.Job = m.NewJob
                GROUP BY m.OldJCCo, m.OldJob
            )
            SELECT s.*, ISNULL(m.MapTuples,0) AS DistinctJobMapTuples,
                   ISNULL(m.CompleteDestinations,0) AS CompleteDestinations,
                   ISNULL(m.ExistingTargetJobs,0) AS ExistingTargetJobs,
                   CASE WHEN m.CompleteDestinations = 1 THEN m.NewJCCo END AS JobMapJCCo,
                   CASE WHEN m.CompleteDestinations = 1 THEN m.NewContract END AS JobMapContract,
                   CASE WHEN m.CompleteDestinations = 1 THEN m.NewJob END AS JobMapJob,
                   CASE WHEN s.OldJob IS NULL THEN ''Legacy job missing''
                        WHEN m.MapTuples IS NULL THEN ''Job crosswalk missing''
                        WHEN m.CompleteDestinations = 0 THEN ''Destination is incomplete''
                        WHEN m.CompleteDestinations > 1 THEN ''Multiple job destinations''
                        WHEN s.ContractMapJCCo IS NOT NULL AND m.NewJCCo <> s.ContractMapJCCo
                            THEN ''Company differs between crosswalks''
                        WHEN s.ContractMapJCCo = m.NewJCCo AND m.NewContract <> s.ContractMapContract
                            THEN ''Contract differs between crosswalks''
                        WHEN m.ExistingTargetJobs = 0 THEN ''Destination job/contract missing in JCJM''
                        WHEN s.ContractMapKeyID IS NULL THEN ''Job resolves; contract crosswalk missing''
                        ELSE ''One destination job resolves'' END AS MappingFinding
            INTO #FTDNBYMapCheck
            FROM #FTDNBYLegacyScope AS s
            LEFT JOIN JobMap AS m ON m.OldJCCo = s.OldJCCo AND m.OldJob = s.OldJob;

            SELECT ''05A Legacy crosswalk coverage'' AS ResultSet, Customer,
                   COUNT_BIG(DISTINCT OldContract) AS LegacyContracts, COUNT_BIG(OldJob) AS LegacyJobs,
                   COUNT_BIG(DISTINCT CASE WHEN ContractMapKeyID IS NOT NULL THEN OldContract END) AS ContractCrosswalkContracts,
                   COUNT_BIG(DISTINCT CASE WHEN ConvType IS NOT NULL THEN OldContract END) AS ContractsWithPopulatedConvType,
                   COUNT_BIG(DISTINCT ContractMapTargetKeyID) AS ExistingContractMapTargets,
                   COUNT_BIG(CASE WHEN DistinctJobMapTuples > 0 THEN 1 END) AS JobsWithCrosswalk,
                   COUNT_BIG(CASE WHEN CompleteDestinations = 1 THEN 1 END) AS JobsWithOneDestination,
                   COUNT_BIG(CASE WHEN CompleteDestinations > 1 THEN 1 END) AS JobsWithMultipleDestinations,
                   COUNT_BIG(CASE WHEN CompleteDestinations = 1 AND ExistingTargetJobs = 1 THEN 1 END) AS UniqueDestinationsFoundInJCJM
            FROM #FTDNBYMapCheck GROUP BY Customer ORDER BY Customer;

            SELECT ''05B Destination agreement'' AS ResultSet, ContractMapJCCo, JobMapJCCo,
                   MappingFinding, COUNT_BIG(OldJob) AS LegacyJobs
            FROM #FTDNBYMapCheck
            GROUP BY ContractMapJCCo, JobMapJCCo, MappingFinding
            ORDER BY ContractMapJCCo, JobMapJCCo, MappingFinding;

            SELECT TOP (@Rows) ''05C Legacy job mapping detail'' AS ResultSet,
                   Customer, OldJCCo, OldContract, OldJob, ConvType, ContractMapJCCo,
                   ContractMapContract, JobMapJCCo, JobMapContract, JobMapJob, CompleteDestinations,
                   ExistingTargetJobs, MappingFinding
            FROM #FTDNBYMapCheck
            ORDER BY CASE WHEN MappingFinding = ''One destination job resolves'' THEN 1 ELSE 0 END,
                     Customer, OldContract, OldJob;',
            N'@Rows int', @Rows = @DisplayRows;
    END
    ELSE
        SELECT '05 Legacy crosswalk coverage' AS ResultSet,
               'Source contract/job tables, udOwnerPO, or the DNBY crosswalk tables are unavailable to this login.' AS Finding;
END;
