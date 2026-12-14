/*
    JF Electric | Vista Field Ticket verification

    Run this batch in a fresh SSMS window in the intended Vista database.
    Read-only against Vista: SELECT, catalog inspection, and local #temp work only.
    The batch reads native module definitions when visible. It never runs Vista
    application procedures. Use a login with SELECT on the inspected objects
    and VIEW DEFINITION for complete discovery.

    1. Inspect the catalog, native billing logic, and JC company 130 sample.
    2. Select one trace company/job. For legacy rows, put a company 1 job from
       the picker in @TraceJob and set @TraceJCCo = 1. Optional months scope
       JCCD posting months only. The billing join must still cover all JB periods.
    3. Fill the evidence block in section 5 using the verified native join
       and status rules. An empty evidence block intentionally yields UNKNOWN.
    4. To preview target groups, enter a destination verified against the
       crosswalk. The script checks that the target JCJM job belongs to that
       contract. The preview uses one original job per bill and one unbilled
       group per original job. It assigns neither ticket numbers nor statuses.

    Native behavior references
    https://help.trimble.com/doc/vista/vista/costs-and-contracts/job-billing/billing/tm-billing/jb-tm-bill-jcdetail-by-seq-form
    https://help.trimble.com/doc/vista/vista/costs-and-contracts/job-cost/costs/jc-field-ticket-add-costs
    https://help.trimble.com/doc/vista/vista/costs-and-contracts/job-cost/jobs-and-contracts-setup/jc-field-ticket-form
*/
SET NOCOUNT ON;

DECLARE @VistaSchema sysname = N'dbo';
DECLARE @SampleJCCo int = 130;
DECLARE @SampleContract varchar(128) = '2000000';
DECLARE @LegacyJCCo int = 1;
DECLARE @RequireLegacyOwnerPO bit = 1;  -- Matches the Overview's sample filter.
DECLARE @TraceJCCo int = 130;
DECLARE @TraceJob varchar(128) = '2000000.01';
DECLARE @FirstCostMonth date = NULL;
DECLARE @LastCostMonth date = NULL;
DECLARE @TargetJCCo int = 130;        -- Enter all three after verifying the crosswalk.
DECLARE @TargetContract varchar(128) = '2000000.';
DECLARE @TargetJob varchar(128) = '2000000.01';
DECLARE @DisplayRows int = 50;
DECLARE @ModuleToRead nvarchar(517) = NULL;  -- Exact schema-qualified name from section 2.
DECLARE @CrosswalkLegacyColumn sysname = NULL;  -- Verified legacy contract or job column.
DECLARE @CrosswalkLegacyValue varchar(128) = NULL;  -- A known contract or job in that column.
DECLARE @CrosswalkCompanyColumn sysname = NULL;  -- Optional verified legacy company column.
DECLARE @JBCostProbeObject nvarchar(517) = NULL;  -- Exact local JB object name from section 1.

IF @DisplayRows IS NULL OR @DisplayRows NOT BETWEEN 1 AND 500
    THROW 50000, 'Set @DisplayRows between 1 and 500.', 1;
IF @FirstCostMonth > @LastCostMonth
    THROW 50001, 'The first cost month must precede or equal the last cost month.', 1;

DECLARE @Sql nvarchar(max);
DECLARE @Prefix nvarchar(258) = QUOTENAME(@VistaSchema) + N'.';

SELECT '00 Run scope' AS ResultSet, DB_NAME() AS VistaDatabase, @VistaSchema AS VistaSchema,
       HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'VIEW DEFINITION') AS CanViewDatabaseDefinitions,
       @TraceJCCo AS TraceJCCo, @TraceJob AS TraceJob,
       @FirstCostMonth AS FirstCostMonth, @LastCostMonth AS LastCostMonth,
       @TargetJCCo AS ProposedJCCo, @TargetContract AS ProposedContract, @TargetJob AS ProposedJob;

/* 1. Objects, columns, keys, and foreign keys */

DROP TABLE IF EXISTS #FTObjects;
SELECT o.object_id, o.name, s.name AS SchemaName, o.type_desc,
       QUOTENAME(s.name) + N'.' + QUOTENAME(o.name) AS QualifiedName,
       CASE WHEN o.name LIKE 'JB%' OR o.name LIKE '[bv]JB%' THEN 'JB candidate'
            WHEN o.name LIKE '%CrossRefContracts%' THEN 'Crosswalk'
            ELSE 'Field Ticket or related object' END AS Role
INTO #FTObjects
FROM sys.objects AS o
JOIN sys.schemas AS s ON s.schema_id = o.schema_id
WHERE o.type IN ('U', 'V', 'SN')
  AND (
      o.name IN ('JCJM','bJCJM','JCCM','bJCCM','JCCI','bJCCI','JCJP','bJCJP',
                 'JCCO','bJCCO','bAPLB','bAPTL','bEMRD','bPMMF','bPOIT','bPRTH',
                 'bRQRL','vPOItemLine','vPOPendingPurchaseOrderItem')
      OR o.name LIKE 'JCCD%' OR o.name LIKE '[bv]JCCD%'
      OR o.name LIKE 'JCFT%' OR o.name LIKE '[bv]JCFT%'
      OR o.name LIKE 'JCCMPO%' OR o.name LIKE '[bv]JCCMPO%'
      OR o.name LIKE 'JB%' OR o.name LIKE '[bv]JB%'
      OR o.name LIKE '%CrossRefContracts%'
      OR EXISTS (
          SELECT 1 FROM sys.columns AS c
          WHERE c.object_id = o.object_id
            AND (c.name = 'FieldTicket' OR c.name LIKE '%JCCD%' OR c.name LIKE '%CostTrans%')
      )
  );

SELECT '01A Expected objects' AS ResultSet, expected.LogicalName, found.QualifiedName,
       found.type_desc, sy.base_object_name AS SynonymTarget,
       CASE WHEN found.object_id IS NULL THEN 'Absent or hidden' ELSE 'Visible' END AS Finding
FROM (VALUES ('JCCM','bJCCM'), ('JCJM','bJCJM'), ('JCFT','bJCFT'),
             ('JCCD','bJCCD'), ('JCCMPO','bJCCMPO'),
             ('budCrossRefContracts','udCrossRefContracts')) AS expected(LogicalName, AlternateName)
LEFT JOIN #FTObjects AS found
    ON found.name IN (expected.LogicalName, expected.AlternateName)
LEFT JOIN sys.synonyms AS sy ON sy.object_id = found.object_id
ORDER BY expected.LogicalName, found.QualifiedName;

/* JB candidates and their visible cost keys, ticket keys, and bill identifiers.
   A similarity in column names supplies a lead. Verify the actual join in section 2. */
SELECT '01B JB candidates' AS ResultSet, o.QualifiedName, o.type_desc,
       c.name AS EvidenceColumn
FROM #FTObjects AS o
LEFT JOIN sys.columns AS c ON c.object_id = o.object_id
   AND (c.name IN ('JCCo','JBCo','ARCo','Job','Contract','Mth','BillMth','BillMonth',
                   'BillNumber','BillNo','CostTrans','FieldTicket','KeyID','Status')
        OR c.name LIKE '%CostTrans%' OR c.name LIKE '%JCCD%' OR c.name LIKE '%BillStatus%'
        OR c.name LIKE '%Invoice%' OR c.name LIKE '%Posted%')
WHERE o.Role = 'JB candidate'
ORDER BY o.QualifiedName, c.column_id;

SELECT '01C Column inventory' AS ResultSet, o.Role, o.QualifiedName, o.type_desc,
       c.column_id, c.name AS ColumnName, t.name AS DeclaredType,
       TYPE_NAME(c.system_type_id) AS BaseType, c.max_length AS MaxBytes,
       c.precision, c.scale, c.collation_name, c.is_nullable, c.is_identity, c.is_computed,
       dc.definition AS DefaultDefinition
FROM #FTObjects AS o
JOIN sys.columns AS c ON c.object_id = o.object_id
JOIN sys.types AS t ON t.user_type_id = c.user_type_id
LEFT JOIN sys.default_constraints AS dc ON dc.object_id = c.default_object_id
WHERE o.Role <> 'JB candidate'
   OR EXISTS (
      SELECT 1 FROM sys.columns AS lead
      WHERE lead.object_id = o.object_id
        AND (lead.name IN ('CostTrans','FieldTicket','BillNumber','BillNo','BillMth','BillMonth')
             OR lead.name LIKE '%CostTrans%' OR lead.name LIKE '%JCCD%')
   )
ORDER BY o.Role, o.QualifiedName, c.column_id;

SELECT '01D Index key order' AS ResultSet, o.QualifiedName, i.name AS IndexName,
       i.is_primary_key, i.is_unique_constraint, i.is_unique, i.is_disabled,
       i.has_filter, i.filter_definition, ic.key_ordinal, c.name AS KeyColumn,
       ic.is_descending_key
FROM #FTObjects AS o
JOIN sys.indexes AS i ON i.object_id = o.object_id
JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE ic.key_ordinal > 0
  AND (i.is_unique = 1 OR o.name IN ('JCCD','bJCCD','JCFT','bJCFT','JCCMPO','bJCCMPO'))
ORDER BY o.QualifiedName, i.is_primary_key DESC, i.name, ic.key_ordinal;

SELECT '01E Foreign key column order' AS ResultSet, fk.name AS ForeignKey,
       QUOTENAME(OBJECT_SCHEMA_NAME(fk.parent_object_id)) + N'.' +
           QUOTENAME(OBJECT_NAME(fk.parent_object_id)) AS FromObject,
       pc.name AS FromColumn,
       QUOTENAME(OBJECT_SCHEMA_NAME(fk.referenced_object_id)) + N'.' +
           QUOTENAME(OBJECT_NAME(fk.referenced_object_id)) AS ToObject,
       rc.name AS ToColumn, fkc.constraint_column_id AS KeyOrdinal,
       fk.is_disabled, fk.is_not_trusted
FROM sys.foreign_keys AS fk
JOIN sys.foreign_key_columns AS fkc ON fkc.constraint_object_id = fk.object_id
JOIN sys.columns AS pc ON pc.object_id = fkc.parent_object_id
    AND pc.column_id = fkc.parent_column_id
JOIN sys.columns AS rc ON rc.object_id = fkc.referenced_object_id
    AND rc.column_id = fkc.referenced_column_id
WHERE EXISTS (SELECT 1 FROM #FTObjects AS o
              WHERE o.object_id IN (fk.parent_object_id, fk.referenced_object_id))
ORDER BY FromObject, fk.name, fkc.constraint_column_id;

/* 2. Find Vista's cost-detail, billing, and ticket logic.
   Inspect joins, pending and posted states, eligibility, credits, and rebills.
   Native reports and views can establish a relationship even without an FK. */

DROP TABLE IF EXISTS #FTModules;
SELECT o.object_id, QUOTENAME(s.name) + N'.' + QUOTENAME(o.name) AS QualifiedName,
       o.type_desc, flags.CostReference, flags.TicketReference, flags.BillingReference
INTO #FTModules
FROM sys.sql_modules AS m
JOIN sys.objects AS o ON o.object_id = m.object_id
JOIN sys.schemas AS s ON s.schema_id = o.schema_id
CROSS APPLY (SELECT UPPER(m.definition) AS Body) AS d
CROSS APPLY (SELECT CHARINDEX(N'JCCD', d.Body) AS CostReference,
                    CHARINDEX(N'JCFT', d.Body) AS TicketReference,
                    CHARINDEX(N'UNBILL', d.Body) AS UnbilledReference,
                    CHARINDEX(N'FIELDTICKET', d.Body) AS TicketColumnReference,
                    CHARINDEX(N'BILL', d.Body) AS BillingReference) AS flags
WHERE (flags.CostReference > 0 AND
       (flags.TicketReference > 0 OR flags.TicketColumnReference > 0
        OR flags.UnbilledReference > 0 OR o.name LIKE '%JB%'))
   OR (flags.TicketReference > 0 AND flags.BillingReference > 0)
   OR o.name LIKE '%Unbilled%' OR o.name LIKE '%JCDetail%';

SELECT TOP (@DisplayRows) '02A Native definition leads' AS ResultSet, n.QualifiedName, n.type_desc,
       CASE WHEN m.definition IS NULL THEN 0 ELSE 1 END AS DefinitionVisible,
       SUBSTRING(m.definition, CASE WHEN n.CostReference > 240 THEN n.CostReference - 240 ELSE 1 END,
                 950) AS CostExcerpt,
       CASE WHEN n.TicketReference > 0 THEN
           SUBSTRING(m.definition, CASE WHEN n.TicketReference > 240
                                        THEN n.TicketReference - 240 ELSE 1 END, 950)
       END AS TicketExcerpt
FROM #FTModules AS n
JOIN sys.sql_modules AS m ON m.object_id = n.object_id
ORDER BY CASE WHEN n.CostReference > 0 AND n.TicketReference > 0 THEN 0
              WHEN n.CostReference > 0 AND n.BillingReference > 0 THEN 1 ELSE 2 END,
         n.QualifiedName;

SELECT DISTINCT '02B Native dependencies' AS ResultSet, n.QualifiedName AS ModuleName,
       sd.referenced_database_name AS ReferencedDatabase,
       COALESCE(sd.referenced_schema_name, OBJECT_SCHEMA_NAME(sd.referenced_id)) AS ReferencedSchema,
       sd.referenced_entity_name AS ReferencedObject
FROM #FTModules AS n
JOIN sys.sql_expression_dependencies AS sd ON sd.referencing_id = n.object_id
WHERE EXISTS (SELECT 1 FROM #FTObjects AS o WHERE o.object_id = sd.referenced_id)
   OR sd.referenced_entity_name LIKE '%JCCD%' OR sd.referenced_entity_name LIKE '%JCFT%'
   OR sd.referenced_entity_name LIKE 'JB%' OR sd.referenced_entity_name LIKE '[bv]JB%'
ORDER BY ModuleName, ReferencedObject;

IF @ModuleToRead IS NOT NULL
    SELECT '02C Requested native definition' AS ResultSet, @ModuleToRead AS ModuleName,
           OBJECT_DEFINITION(OBJECT_ID(@ModuleToRead)) AS Definition;

/* 3. Pull narrowly scoped Vista sample records and a legacy job picker. */

DECLARE @ContractObject nvarchar(517) =
    CASE WHEN OBJECT_ID(@Prefix + N'[bJCCM]','U') IS NOT NULL THEN @Prefix + N'[bJCCM]'
         WHEN OBJECT_ID(@Prefix + N'[JCCM]') IS NOT NULL THEN @Prefix + N'[JCCM]' END;
DECLARE @JobObject nvarchar(517) =
    CASE WHEN OBJECT_ID(@Prefix + N'[bJCJM]','U') IS NOT NULL THEN @Prefix + N'[bJCJM]'
         WHEN OBJECT_ID(@Prefix + N'[JCJM]') IS NOT NULL THEN @Prefix + N'[JCJM]' END;
DECLARE @CostObject nvarchar(517) =
    CASE WHEN OBJECT_ID(@Prefix + N'[bJCCD]','U') IS NOT NULL THEN @Prefix + N'[bJCCD]'
         WHEN OBJECT_ID(@Prefix + N'[JCCD]') IS NOT NULL THEN @Prefix + N'[JCCD]' END;
DECLARE @TicketObject nvarchar(517) =
    CASE WHEN OBJECT_ID(@Prefix + N'[bJCFT]','U') IS NOT NULL THEN @Prefix + N'[bJCFT]'
         WHEN OBJECT_ID(@Prefix + N'[JCFT]') IS NOT NULL THEN @Prefix + N'[JCFT]' END;
DECLARE @ContractId int = OBJECT_ID(@ContractObject);
DECLARE @JobId int = OBJECT_ID(@JobObject);
DECLARE @CostId int = OBJECT_ID(@CostObject);

IF HAS_PERMS_BY_NAME(@ContractObject, 'OBJECT', 'SELECT') = 1
   AND HAS_PERMS_BY_NAME(@JobObject, 'OBJECT', 'SELECT') = 1
   AND (SELECT COUNT(*) FROM sys.columns WHERE object_id = @ContractId
        AND name IN ('JCCo','Contract','Customer','ContractStatus','DefaultBillType','udOwnerPO')) = 6
   AND (SELECT COUNT(*) FROM sys.columns WHERE object_id = @JobId
        AND name IN ('JCCo','Contract','Job')) = 3
BEGIN
    SET @Sql = N'SELECT TOP (@rows) ''03A Legacy job picker'' AS ResultSet,
           c.JCCo, c.Contract, j.Job, c.Customer, c.udOwnerPO
        FROM ' + @ContractObject + N' AS c
        JOIN ' + @JobObject + N' AS j ON j.JCCo = c.JCCo AND j.Contract = c.Contract
        WHERE c.JCCo = @co AND c.ContractStatus = 1 AND c.DefaultBillType = ''T''
          AND c.Customer IN (1355, 1356) AND (@requirePO = 0 OR c.udOwnerPO IS NOT NULL)
        ORDER BY c.Customer, c.Contract, j.Job;';
    EXEC sys.sp_executesql @Sql, N'@rows int, @co int, @requirePO bit',
         @rows = @DisplayRows, @co = @LegacyJCCo, @requirePO = @RequireLegacyOwnerPO;
END
ELSE
    SELECT '03A Legacy job picker' AS ResultSet, 'Required objects, columns, or SELECT permission unavailable' AS Finding;

-- Probe the physical table first to show its available fields. Also list views in section 1.
DECLARE @Probes TABLE (ProbeOrder int PRIMARY KEY, BaseName sysname, ViewName sysname);
INSERT @Probes VALUES (1,'bJCCM','JCCM'), (2,'bJCJM','JCJM'),
                      (3,'bJCCMPO','JCCMPO'), (4,'bJCFT','JCFT');
DECLARE @ProbeOrder int = 1;
DECLARE @ProbeObject nvarchar(517);
DECLARE @ProbeId int;
DECLARE @Projection nvarchar(max);
WHILE @ProbeOrder <= 4
BEGIN
    SELECT @ProbeObject =
        CASE WHEN OBJECT_ID(@Prefix + QUOTENAME(BaseName),'U') IS NOT NULL
             THEN @Prefix + QUOTENAME(BaseName) ELSE @Prefix + QUOTENAME(ViewName) END
    FROM @Probes WHERE ProbeOrder = @ProbeOrder;
    SET @ProbeId = OBJECT_ID(@ProbeObject);
    IF HAS_PERMS_BY_NAME(@ProbeObject, 'OBJECT', 'SELECT') = 1
       AND (SELECT COUNT(*) FROM sys.columns WHERE object_id = @ProbeId
            AND name IN ('JCCo','Contract')) = 2
    BEGIN
        SELECT @Projection = STUFF((
            SELECT N', x.' + QUOTENAME(c.name)
            FROM sys.columns AS c
            WHERE c.object_id = @ProbeId
              AND (c.name IN ('JCCo','Contract','Job','Customer','udOwnerPO','FieldTicket',
                              'KeyID','Status','Description','DefaultBillType','ContractStatus')
                   OR c.name LIKE '%Template%' OR c.name LIKE '%ProjectMgr%'
                   OR c.name LIKE '%ProjMgr%' OR c.name LIKE '%CustomerPO%'
                   OR c.name LIKE '%OwnerPO%' OR c.name LIKE '%Bill%' OR c.name LIKE '%Invoice%'
                   OR c.name LIKE '%Limit%' OR c.name LIKE '%Inactive%')
            ORDER BY c.column_id FOR XML PATH(''), TYPE).value('.', 'nvarchar(max)'),1,2,N'');
        SET @Sql = N'SELECT TOP (@rows) ''03B Contract sample'' AS ResultSet,
                   @name AS VistaObject, ' + @Projection + N'
            FROM ' + @ProbeObject + N' AS x
            WHERE x.JCCo = @co AND x.Contract IN (@contract, @contract + ''.'')
            ORDER BY x.Contract;';
        EXEC sys.sp_executesql @Sql,
             N'@rows int, @co int, @contract varchar(128), @name nvarchar(517)',
             @rows = @DisplayRows, @co = @SampleJCCo, @contract = @SampleContract,
             @name = @ProbeObject;
    END
    ELSE
        SELECT '03B Contract sample' AS ResultSet, @ProbeObject AS VistaObject,
               'Required objects, columns, or SELECT permission unavailable' AS Finding;
    SET @ProbeOrder += 1;
END;

-- Optional custom crosswalk probe. Enter only names verified in section 1.
DECLARE @CrosswalkObject nvarchar(517) = @Prefix + N'[budCrossRefContracts]';
IF @CrosswalkLegacyColumn IS NOT NULL AND @CrosswalkLegacyValue IS NOT NULL
BEGIN
    IF HAS_PERMS_BY_NAME(@CrosswalkObject, 'OBJECT', 'SELECT') = 1
       AND EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID(@CrosswalkObject)
                   AND name = @CrosswalkLegacyColumn)
       AND (@CrosswalkCompanyColumn IS NULL OR
            EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID(@CrosswalkObject)
                    AND name = @CrosswalkCompanyColumn))
    BEGIN
        SET @Sql = N'SELECT TOP (@rows) ''03C Crosswalk sample'' AS ResultSet, x.*
            FROM ' + @CrosswalkObject + N' AS x WHERE x.' + QUOTENAME(@CrosswalkLegacyColumn) +
            N' = @legacyValue' +
            CASE WHEN @CrosswalkCompanyColumn IS NULL THEN N''
                 ELSE N' AND x.' + QUOTENAME(@CrosswalkCompanyColumn) + N' = @co' END + N';';
        EXEC sys.sp_executesql @Sql, N'@rows int, @co int, @legacyValue varchar(128)',
             @rows = @DisplayRows, @co = @LegacyJCCo, @legacyValue = @CrosswalkLegacyValue;
    END
    ELSE
        SELECT '03C Crosswalk sample' AS ResultSet, 'Verify the crosswalk columns and SELECT permission' AS Finding;
END;

/* 4. Read JCCD for the selected job and test the candidate cost-row key.
   Confirm the actual key in section 1. The six columns below are a probe
   of this job's data. KeyID is also surfaced when present for native joins. */

IF @TraceJCCo IS NULL OR NULLIF(LTRIM(RTRIM(@TraceJob)), '') IS NULL
BEGIN
    SELECT '04A Cost trace skipped' AS ResultSet, 'Enter a trace company and exact job' AS Finding;
    RETURN;
END;

IF ISNULL(HAS_PERMS_BY_NAME(@CostObject, 'OBJECT', 'SELECT'), 0) <> 1
   OR (SELECT COUNT(*) FROM sys.columns WHERE object_id = @CostId
       AND name IN ('JCCo','Job','Phase','CostType','Mth','CostTrans')) <> 6
BEGIN
    SELECT '04A Cost trace skipped' AS ResultSet,
           'JCCD objects, expected cost-key columns, or SELECT permission unavailable' AS Finding;
    RETURN;
END;

DROP TABLE IF EXISTS #FTCostScope;
CREATE TABLE #FTCostScope (
    TraceCostID bigint IDENTITY PRIMARY KEY,
    JCCo int, Job varchar(128) COLLATE DATABASE_DEFAULT, Phase varchar(128) COLLATE DATABASE_DEFAULT,
    CostType int, Mth datetime2(7), CostTrans bigint,
    CostKeyID nvarchar(128) COLLATE DATABASE_DEFAULT,
    ActualCost decimal(28,6), CurrentFieldTicket nvarchar(128) COLLATE DATABASE_DEFAULT
);

SET @Sql = N'INSERT #FTCostScope (JCCo, Job, Phase, CostType, Mth, CostTrans,
                                  CostKeyID, ActualCost, CurrentFieldTicket)
    SELECT c.JCCo, c.Job, c.Phase, c.CostType, c.Mth, c.CostTrans, ' +
    CASE WHEN COL_LENGTH(@CostObject, 'KeyID') IS NOT NULL
         THEN N'CONVERT(nvarchar(128), c.KeyID)' ELSE N'NULL' END + N', ' +
    CASE WHEN COL_LENGTH(@CostObject, 'ActualCost') IS NOT NULL
         THEN N'CONVERT(decimal(28,6), c.ActualCost)' ELSE N'NULL' END + N', ' +
    CASE WHEN COL_LENGTH(@CostObject, 'FieldTicket') IS NOT NULL
         THEN N'CONVERT(nvarchar(128), c.FieldTicket)' ELSE N'NULL' END + N'
    FROM ' + @CostObject + N' AS c
    WHERE c.JCCo = @co AND c.Job = @job
      AND (@first IS NULL OR c.Mth >= @first)
      AND (@last IS NULL OR c.Mth <= @last)
    OPTION (RECOMPILE);';
EXEC sys.sp_executesql @Sql, N'@co int, @job varchar(128), @first date, @last date',
     @co = @TraceJCCo, @job = @TraceJob, @first = @FirstCostMonth, @last = @LastCostMonth;

SELECT '04A Cost scope' AS ResultSet, @CostObject AS VistaObject, COUNT_BIG(*) AS CostRows,
       MIN(Mth) AS FirstObservedMonth, MAX(Mth) AS LastObservedMonth,
       CASE WHEN COL_LENGTH(@CostObject, 'FieldTicket') IS NULL THEN 'Column absent or hidden'
            ELSE 'JCCD FieldTicket column present' END AS TicketStorageFinding
FROM #FTCostScope;

SELECT TOP (@DisplayRows) '04B Cost sample' AS ResultSet, *
FROM #FTCostScope
ORDER BY Mth, Phase, CostType, CostTrans;

IF NOT EXISTS (SELECT 1 FROM #FTCostScope)
BEGIN
    SELECT '04C Trace skipped' AS ResultSet, 'No costs in the selected job and month range' AS Finding;
    RETURN;
END;

IF EXISTS (SELECT 1 FROM #FTCostScope
           WHERE JCCo IS NULL OR Job IS NULL OR Phase IS NULL
              OR CostType IS NULL OR Mth IS NULL OR CostTrans IS NULL)
   OR EXISTS (SELECT 1 FROM #FTCostScope GROUP BY JCCo, Job, Phase, CostType, Mth, CostTrans
              HAVING COUNT_BIG(*) > 1)
BEGIN
    SELECT TOP (@DisplayRows) '04C Cost key exceptions' AS ResultSet,
           JCCo, Job, Phase, CostType, Mth, CostTrans, COUNT_BIG(*) AS RowsForKey
    FROM #FTCostScope
    GROUP BY JCCo, Job, Phase, CostType, Mth, CostTrans
    HAVING COUNT_BIG(*) > 1 OR JCCo IS NULL OR Job IS NULL OR Phase IS NULL
        OR CostType IS NULL OR Mth IS NULL OR CostTrans IS NULL
    ORDER BY RowsForKey DESC, Mth, Phase, CostType, CostTrans;
    RETURN;
END;

-- Optional JB direct-key probe for objects with all six same-named columns.
-- Zero matches, or even a unique match, cannot establish a billing state.
IF @JBCostProbeObject IS NOT NULL
BEGIN
    DECLARE @JBProbeName nvarchar(517);
    SELECT @JBProbeName = QualifiedName FROM #FTObjects
    WHERE QualifiedName = @JBCostProbeObject AND Role = 'JB candidate' AND type_desc IN ('USER_TABLE','VIEW');
    IF HAS_PERMS_BY_NAME(@JBProbeName, 'OBJECT', 'SELECT') = 1
       AND (SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID(@JBProbeName)
            AND name IN ('JCCo','Job','Phase','CostType','Mth','CostTrans')) = 6
    BEGIN
        SET @Sql = N'SELECT ''04D JB direct-key probe'' AS ResultSet, @name AS VistaObject,
                   matched.MatchRows, COUNT_BIG(*) AS CostRows
            FROM #FTCostScope AS c
            CROSS APPLY (
                SELECT COUNT_BIG(*) AS MatchRows FROM ' + @JBProbeName + N' AS b
                WHERE b.JCCo = c.JCCo AND b.Job = c.Job AND b.Phase = c.Phase
                  AND b.CostType = c.CostType AND b.Mth = c.Mth AND b.CostTrans = c.CostTrans
            ) AS matched
            GROUP BY matched.MatchRows ORDER BY matched.MatchRows;';
        EXEC sys.sp_executesql @Sql, N'@name nvarchar(517)', @name = @JBProbeName;
    END
    ELSE
        SELECT '04D JB direct-key probe' AS ResultSet,
               'Requires a visible JB table or view with all six matching key columns and SELECT permission' AS Finding;
END;

-- Check existing links only when the cost row exposes a direct ticket field.
-- Counts show whether company + ticket is unique and agrees with the job's contract.
IF COL_LENGTH(@CostObject, 'FieldTicket') IS NOT NULL
   AND HAS_PERMS_BY_NAME(@JobObject, 'OBJECT', 'SELECT') = 1
   AND HAS_PERMS_BY_NAME(@TicketObject, 'OBJECT', 'SELECT') = 1
   AND (SELECT COUNT(*) FROM sys.columns WHERE object_id = @JobId
        AND name IN ('JCCo','Job','Contract')) = 3
   AND (SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID(@TicketObject)
        AND name IN ('JCCo','Contract','FieldTicket')) = 3
BEGIN
    SET @Sql = N';WITH TicketedSample AS (
            SELECT TOP (@rows) * FROM #FTCostScope
            WHERE NULLIF(LTRIM(RTRIM(CurrentFieldTicket)), '''') IS NOT NULL
            ORDER BY Mth, Phase, CostType, CostTrans
        )
        SELECT ''04E Existing JCFT direct-link probe'' AS ResultSet,
               c.JCCo, c.Job, c.Phase, c.CostType, c.Mth, c.CostTrans, c.CurrentFieldTicket,
               j.JobRows, j.Contract AS JobContract, f.CompanyTicketRows, fc.SameContractRows
        FROM TicketedSample AS c
        CROSS APPLY (
            SELECT COUNT_BIG(*) AS JobRows, MIN(x.Contract) AS Contract
            FROM ' + @JobObject + N' AS x WHERE x.JCCo = c.JCCo AND x.Job = c.Job
        ) AS j
        CROSS APPLY (
            SELECT COUNT_BIG(*) AS CompanyTicketRows
            FROM ' + @TicketObject + N' AS x
            WHERE x.JCCo = c.JCCo AND CONVERT(nvarchar(128), x.FieldTicket) = c.CurrentFieldTicket
        ) AS f
        CROSS APPLY (
            SELECT COUNT_BIG(*) AS SameContractRows
            FROM ' + @TicketObject + N' AS x
            WHERE j.JobRows = 1 AND x.Contract = j.Contract AND x.JCCo = c.JCCo
              AND CONVERT(nvarchar(128), x.FieldTicket) = c.CurrentFieldTicket
        ) AS fc
        ORDER BY c.Mth, c.Phase, c.CostType, c.CostTrans;';
    EXEC sys.sp_executesql @Sql, N'@rows int', @rows = @DisplayRows;
END
ELSE
    SELECT '04E Existing JCFT direct-link probe' AS ResultSet,
           'Direct columns unavailable. Inspect native ticket cost-detail joins in section 2.' AS Finding;

/* 5. Supply evidence from the verified native Vista join.

   Use SELECT-only queries in the two INSERT blocks below. This is the section
   to complete after inspecting the installation's native SQL and sample records.

   Billing evidence
   Start at #FTCostScope and join to the native JB cost detail or bridge using
   the complete verified cost key, then to the JB bill record using its complete
   key. Verify the bill belongs to the correct contract and company. Use the
   native predicates for final billing versus pending, void, credit, or rebill.
   Add BILLED only for a qualifying final bill. Use IN_PROCESS for active
   pending bills and REVIEW for unresolved, split, or reversal evidence.
   If the actual bill header key has more components than company/month/number,
   extend those columns throughout sections 5 and 6 before interpreting groups.

   Unbilled evidence
   Use Vista's native unbilled T&M selection or a separately verified equivalent
   to emit UNBILLED. Apply the actual charge type, cost source, billing options,
   and status checks. Use EXCLUDED if the cost is ineligible. Missing JB matches
   alone are insufficient. Keep the same TraceCostID across both queries.
*/

DROP TABLE IF EXISTS #FTCostEvidence;
CREATE TABLE #FTCostEvidence (
    TraceCostID bigint NOT NULL,
    EvidenceState varchar(12) NOT NULL CHECK (EvidenceState IN
        ('BILLED','UNBILLED','IN_PROCESS','EXCLUDED','REVIEW')),
    BillCompany int NULL,
    BillMonth date NULL,
    BillNumber varchar(128) COLLATE DATABASE_DEFAULT NULL
);

/*
INSERT #FTCostEvidence (TraceCostID, EvidenceState, BillCompany, BillMonth, BillNumber)
SELECT c.TraceCostID, <verified billing state>,
       <bill header company>, <bill header month>, <bill header number>
FROM #FTCostScope AS c
JOIN <verified cost detail or bridge> AS d ON <verified JCCD key join>
JOIN <verified JB bill header> AS b ON <verified full JB key join>
WHERE <verified billing predicates>;

INSERT #FTCostEvidence (TraceCostID, EvidenceState)
SELECT c.TraceCostID, <UNBILLED or EXCLUDED according to verified native rule>
FROM #FTCostScope AS c
JOIN <verified Vista cost eligibility query> AS eligible ON <verified JCCD key join>;
*/

INSERT #FTCostEvidence (TraceCostID, EvidenceState, BillCompany, BillMonth, BillNumber)
SELECT s.TraceCostID, state.EvidenceState,
       CASE WHEN c.JBBillStatus = '1' THEN h.JBCo END,
       CASE WHEN c.JBBillStatus = '1' THEN h.BillMonth END,
       CASE WHEN c.JBBillStatus = '1' THEN h.BillNumber END
FROM #FTCostScope AS s
JOIN dbo.bJCCD AS c ON c.JCCo = s.JCCo AND c.Job = s.Job AND c.Phase = s.Phase
   AND c.CostType = s.CostType AND c.Mth = s.Mth AND c.CostTrans = s.CostTrans
JOIN dbo.bJCJM AS j ON j.JCCo = c.JCCo AND j.Job = c.Job
JOIN dbo.bJCCM AS cm ON cm.JCCo = j.JCCo AND cm.Contract = j.Contract
LEFT JOIN dbo.bJBTM AS t ON t.JBCo = cm.JCCo AND t.Template = cm.JBTemplate
LEFT JOIN dbo.bJBIN AS h ON h.JBCo = c.JCCo AND h.BillMonth = c.JBBillMonth
   AND h.BillNumber = c.JBBillNumber AND h.Contract = j.Contract AND h.BillType IN ('T','B')
OUTER APPLY (
   SELECT COUNT_BIG(*) AS BridgeRows,
          COUNT_BIG(CASE WHEN d.KeyID IS NOT NULL THEN 1 END) AS MatchingLineRows
   FROM dbo.bJBIJ AS b
   LEFT JOIN dbo.bJBID AS d ON d.JBCo = b.JBCo AND d.BillMonth = b.BillMonth
       AND d.BillNumber = b.BillNumber AND d.Line = b.Line AND d.Seq = b.Seq
       AND b.BillStatus = 1
       AND b.BillMonth = h.BillMonth AND b.BillNumber = h.BillNumber
   WHERE b.JBCo = c.JCCo AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans
) AS bridge
CROSS APPLY (VALUES (CASE
   WHEN c.JBBillStatus = '2' AND bridge.MatchingLineRows = 0 THEN 'EXCLUDED'
   WHEN c.JBBillStatus = '1' AND bridge.BridgeRows = 1 AND bridge.MatchingLineRows = 1
       THEN CASE WHEN h.ARTrans IS NOT NULL THEN 'BILLED' ELSE 'IN_PROCESS' END
   WHEN ISNULL(c.JBBillStatus,'0') = '0' AND c.JBBillMonth IS NULL
       AND ISNULL(c.JBBillNumber,0) = 0 AND bridge.BridgeRows = 0 AND t.Template IS NOT NULL
       THEN CASE WHEN c.Source IN ('AP Entry','JC CostAdj','EMRev','PR Entry','JC MatUse','MS Tickets',
                         'IN MatlOrd','AR Receipt','SM WorkOrd',
                         CASE t.IncludePOReceipts WHEN 'Y' THEN 'PO Receipt' END)
                 THEN 'UNBILLED' ELSE 'EXCLUDED' END
   ELSE 'REVIEW' END)) AS state(EvidenceState);

/* 6. Compare evidence and preview target JCFT groups without assigning tickets. */

DECLARE @VerifiedTargetJobs bigint = NULL;
IF @TargetJCCo IS NOT NULL AND @TargetContract IS NOT NULL AND @TargetJob IS NOT NULL
   AND HAS_PERMS_BY_NAME(@JobObject, 'OBJECT', 'SELECT') = 1
   AND (SELECT COUNT(*) FROM sys.columns WHERE object_id = @JobId
        AND name IN ('JCCo','Contract','Job')) = 3
BEGIN
    SET @Sql = N'SELECT @matches = COUNT_BIG(*) FROM ' + @JobObject + N'
        WHERE JCCo = @co AND Contract = @contract AND Job = @job;';
    EXEC sys.sp_executesql @Sql,
         N'@co int, @contract varchar(128), @job varchar(128), @matches bigint OUTPUT',
         @co = @TargetJCCo, @contract = @TargetContract, @job = @TargetJob,
         @matches = @VerifiedTargetJobs OUTPUT;
END;

DECLARE @TargetFinding varchar(80) = CASE
    WHEN @VerifiedTargetJobs = 1 THEN 'Supplied destination matches one JCJM row'
    WHEN @VerifiedTargetJobs = 0 THEN 'Supplied destination was not found in JCJM'
    WHEN @VerifiedTargetJobs > 1 THEN 'Supplied destination matches multiple JCJM rows'
    ELSE 'Supply a crosswalk-verified target and confirm JCJM access' END;

SELECT '06A Evidence and target checks' AS ResultSet, COUNT_BIG(*) AS EvidenceRows,
       COUNT_BIG(CASE WHEN c.TraceCostID IS NULL THEN 1 END) AS OutOfScopeEvidenceRows,
       @TargetFinding AS TargetFinding
FROM #FTCostEvidence AS e
LEFT JOIN #FTCostScope AS c ON c.TraceCostID = e.TraceCostID;

DROP TABLE IF EXISTS #FTDecisions;
;WITH DistinctBills AS (
    SELECT DISTINCT TraceCostID, BillCompany, BillMonth, BillNumber
    FROM #FTCostEvidence
    WHERE EvidenceState = 'BILLED' AND BillCompany IS NOT NULL AND BillMonth IS NOT NULL
      AND NULLIF(LTRIM(RTRIM(BillNumber)), '') IS NOT NULL
),
Bills AS (
    SELECT TraceCostID, COUNT_BIG(*) AS BillCount,
           MIN(BillCompany) AS BillCompany, MIN(BillMonth) AS BillMonth, MIN(BillNumber) AS BillNumber
    FROM DistinctBills GROUP BY TraceCostID
),
States AS (
    SELECT TraceCostID,
           MAX(CASE WHEN EvidenceState = 'BILLED' THEN 1 ELSE 0 END) AS HasBilled,
           MAX(CASE WHEN EvidenceState = 'UNBILLED' THEN 1 ELSE 0 END) AS HasUnbilled,
           MAX(CASE WHEN EvidenceState = 'IN_PROCESS' THEN 1 ELSE 0 END) AS HasInProcess,
           MAX(CASE WHEN EvidenceState = 'EXCLUDED' THEN 1 ELSE 0 END) AS HasExcluded,
           MAX(CASE WHEN EvidenceState = 'REVIEW' THEN 1 ELSE 0 END) AS NeedsReview,
           MAX(CASE WHEN EvidenceState = 'BILLED'
                         AND (BillCompany IS NULL OR BillMonth IS NULL
                              OR NULLIF(LTRIM(RTRIM(BillNumber)), '') IS NULL)
                    THEN 1 ELSE 0 END) AS IncompleteBillKey
    FROM #FTCostEvidence GROUP BY TraceCostID
)
SELECT c.TraceCostID, c.JCCo, c.Job, c.Phase, c.CostType, c.Mth, c.CostTrans, c.CostKeyID,
       c.ActualCost, c.CurrentFieldTicket, outcome.Outcome, ISNULL(b.BillCount, 0) AS BillCount,
       CASE WHEN outcome.Outcome = 'BILLED' THEN b.BillCompany END AS BillCompany,
       CASE WHEN outcome.Outcome = 'BILLED' THEN b.BillMonth END AS BillMonth,
       CASE WHEN outcome.Outcome = 'BILLED' THEN b.BillNumber END AS BillNumber
INTO #FTDecisions
FROM #FTCostScope AS c
LEFT JOIN States AS s ON s.TraceCostID = c.TraceCostID
LEFT JOIN Bills AS b ON b.TraceCostID = c.TraceCostID
CROSS APPLY (VALUES (CASE
    WHEN s.TraceCostID IS NULL THEN 'UNKNOWN'
    WHEN s.NeedsReview = 1 THEN 'REVIEW'
    WHEN s.IncompleteBillKey = 1 THEN 'INCOMPLETE BILL KEY'
    WHEN b.BillCount > 1 THEN 'MULTIPLE BILLS'
    WHEN s.HasBilled + s.HasUnbilled + s.HasInProcess + s.HasExcluded > 1 THEN 'CONFLICT'
    WHEN s.HasBilled = 1 AND b.BillCount = 1 THEN 'BILLED'
    WHEN s.HasUnbilled = 1 THEN 'UNBILLED'
    WHEN s.HasInProcess = 1 THEN 'IN_PROCESS'
    WHEN s.HasExcluded = 1 THEN 'EXCLUDED'
    ELSE 'UNKNOWN' END)) AS outcome(Outcome);

SELECT '06B Reconciliation by cost outcome' AS ResultSet, Outcome, COUNT_BIG(*) AS CostRows,
       COUNT_BIG(ActualCost) AS RowsWithActualCost, SUM(ActualCost) AS ActualCost
FROM #FTDecisions GROUP BY Outcome ORDER BY Outcome;

SELECT TOP (@DisplayRows) '06C Cost outcomes sample' AS ResultSet, *
FROM #FTDecisions
ORDER BY CASE WHEN Outcome IN ('BILLED','UNBILLED') THEN 1 ELSE 0 END,
         Mth, Phase, CostType, CostTrans;

SELECT TOP (@DisplayRows) '06D Bill and exception evidence' AS ResultSet, d.Outcome,
       d.JCCo, d.Job, d.Phase, d.CostType, d.Mth, d.CostTrans,
       e.EvidenceState, e.BillCompany, e.BillMonth, e.BillNumber
FROM #FTDecisions AS d
JOIN #FTCostEvidence AS e ON e.TraceCostID = d.TraceCostID
ORDER BY CASE WHEN d.Outcome IN ('BILLED','UNBILLED') THEN 1 ELSE 0 END,
         d.Mth, d.Phase, d.CostType, d.CostTrans, e.BillCompany, e.BillMonth, e.BillNumber;

SELECT '06E Proposed JCFT groups' AS ResultSet, JCCo AS OriginalJCCo, Job AS OriginalJob,
       CASE WHEN @VerifiedTargetJobs = 1 THEN @TargetJCCo END AS ProposedJCCo,
       CASE WHEN @VerifiedTargetJobs = 1 THEN @TargetContract END AS ProposedContract,
       CASE WHEN @VerifiedTargetJobs = 1 THEN @TargetJob END AS ProposedJobContext,
       @TargetFinding AS TargetFinding, Outcome, BillCompany, BillMonth, BillNumber,
       COUNT_BIG(*) AS CostRows, COUNT_BIG(ActualCost) AS RowsWithActualCost, SUM(ActualCost) AS ActualCost
FROM #FTDecisions
WHERE Outcome IN ('BILLED','UNBILLED')
GROUP BY JCCo, Job, Outcome, BillCompany, BillMonth, BillNumber
ORDER BY OriginalJCCo, OriginalJob, Outcome, BillCompany, BillMonth, BillNumber;

SET NOCOUNT ON;

SELECT cm.Customer, cm.JCCo, cm.Contract, cm.JBTemplate, j.Job, j.ProjectMgr,
       CONVERT(varchar(30),cm.udOwnerPO) AS LegacyPO,
       x.NewJCCo, x.NewContract, dest.KeyID AS TargetContractKey,
       jobs.AllTargetJobs, jobs.SamePM, jobs.CandidateJob,
       po.KeyID AS TargetPOKey
INTO #FTLegacyMap
FROM CV_Viewpoint_Source.dbo.bJCCM AS cm
JOIN CV_Viewpoint_Source.dbo.bJCJM AS j ON j.JCCo = cm.JCCo AND j.Contract = cm.Contract
LEFT JOIN dbo.budCrossRefContracts AS x ON x.OldJCCo = cm.JCCo AND x.OldContract = cm.Contract COLLATE DATABASE_DEFAULT
LEFT JOIN dbo.bJCCM AS dest ON dest.JCCo = x.NewJCCo AND dest.Contract = x.NewContract
LEFT JOIN dbo.vJCCMPO AS po ON po.JCCo = x.NewJCCo AND po.Contract = x.NewContract
    AND po.CustomerPO = CONVERT(varchar(30),cm.udOwnerPO) COLLATE DATABASE_DEFAULT
OUTER APPLY (
    SELECT COUNT_BIG(*) AS AllTargetJobs,
           COUNT_BIG(CASE WHEN w.PMMatches = 1 THEN 1 END) AS SamePM,
           MIN(CASE WHEN w.PMMatches = 1 THEN w.Job END) AS CandidateJob
    FROM (
        SELECT dj.Job, CASE WHEN dj.ProjectMgr = j.ProjectMgr THEN 1 ELSE 0 END AS PMMatches
        FROM dbo.bJCJM AS dj WHERE dj.JCCo = x.NewJCCo AND dj.Contract = x.NewContract
    ) AS w
) AS jobs
WHERE cm.JCCo = 1 AND cm.Customer IN (1355,1356)
  AND cm.ContractStatus = '1' AND cm.DefaultBillType = 'T';

SELECT '01 Source-scope mapping coverage' AS ResultSet, Customer,
       CASE WHEN LegacyPO IS NULL THEN 'NULL PO' ELSE 'NON-NULL PO' END AS POFilter,
       COUNT_BIG(DISTINCT Contract) AS LegacyContracts, COUNT_BIG(*) AS LegacyJobs,
       COUNT_BIG(DISTINCT CASE WHEN NewJCCo IS NOT NULL AND NewContract IS NOT NULL THEN Contract END) AS CrosswalkContracts,
       COUNT_BIG(DISTINCT TargetContractKey) AS ExistingTargetContracts,
       COUNT_BIG(CASE WHEN SamePM = 1 THEN 1 END) AS JobsWithOneSameNumberPM,
       COUNT_BIG(CASE WHEN SamePM > 1 THEN 1 END) AS JobsWithMultipleSameNumberPM,
       COUNT_BIG(CASE WHEN TargetPOKey IS NOT NULL THEN 1 END) AS JobsWithPOAtTargetContract
FROM #FTLegacyMap
GROUP BY Customer, CASE WHEN LegacyPO IS NULL THEN 'NULL PO' ELSE 'NON-NULL PO' END
ORDER BY Customer, POFilter;

SELECT TOP (8) '02 AR-interfaced DNBY costs with existing tickets' AS ResultSet, c.Job, c.Mth, c.CostTrans,
       h.BillMonth, h.BillNumber, h.ARTrans, b.Line, b.Seq,
       f.KeyID AS TicketKeyID, f.FieldTicket, f.Status, f.JBBillMonth, f.JBBillNumber
FROM dbo.vJCFT AS f
JOIN dbo.bJCCD AS c ON c.JCFTKeyID = f.KeyID
JOIN dbo.bJBIN AS h ON h.JBCo = c.JCCo AND h.BillMonth = c.JBBillMonth AND h.BillNumber = c.JBBillNumber
    AND h.Contract = f.Contract
JOIN dbo.bJBIJ AS b ON b.JBCo = h.JBCo AND b.BillMonth = h.BillMonth AND b.BillNumber = h.BillNumber
    AND b.JCMonth = c.Mth AND b.JCTrans = c.CostTrans AND b.BillStatus = 1
JOIN dbo.bJBID AS d ON d.JBCo = b.JBCo AND d.BillMonth = b.BillMonth AND d.BillNumber = b.BillNumber
    AND d.Line = b.Line AND d.Seq = b.Seq
WHERE f.JCCo = 130 AND c.JCCo = f.JCCo AND c.JBBillStatus = '1'
  AND h.BillType IN ('T','B') AND h.ARTrans IS NOT NULL;

SELECT '03 Sample ticket references and source fields' AS ResultSet, tk.FieldTicket,
       tk.KeyID, tk.Status, tk.Contract, tk.TicketJob, tk.JBBillMonth, tk.JBBillNumber,
       po.KeyID AS CustomerPOKey, cost.Job, cost.JBBillStatus, COUNT_BIG(*) AS CostRows
FROM dbo.vJCFT AS tk
JOIN dbo.bJCCD AS cost ON cost.JCFTKeyID = tk.KeyID AND cost.JCCo = tk.JCCo
LEFT JOIN dbo.vJCCMPO AS po ON po.JCCo = tk.JCCo AND po.Contract = tk.Contract AND po.CustomerPO = tk.CustomerPO
WHERE tk.JCCo = 130 AND tk.Contract = '2000000.'
  AND (tk.FieldTicket = 53 OR tk.FieldTicket IN (
       SELECT TOP (1) t.FieldTicket FROM dbo.vJCFT AS t
       WHERE t.JCCo = tk.JCCo AND t.Contract = tk.Contract AND t.Status = 'O'
       ORDER BY t.FieldTicket))
GROUP BY tk.FieldTicket, tk.KeyID, tk.Status, tk.Contract, tk.TicketJob, tk.JBBillMonth, tk.JBBillNumber,
       po.KeyID, cost.Job, cost.JBBillStatus
ORDER BY tk.FieldTicket, cost.Job, cost.JBBillStatus;
