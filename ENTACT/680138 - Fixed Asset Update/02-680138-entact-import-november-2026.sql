/*
Ticket #680138 | ENTACT | Vista EM Asset Setup | EM company 1 | Phase 2 - November import

Run this entire batch in SSMS with the Vista test database selected first.
Preview is the default. It shows the planned work and Vista metadata without
changing Vista records. Before running ROLLBACK or COMMIT, copy the server,
database, work count, and work key hash from the reviewed phase preview.
Load dbo.BIG_EM_Assets_Import with 00-680138-entact-load-workbook.sql first.

Run against a database where October disposal is complete. A disposal rollback
does not leave that state in place. After Kim approves the committed disposal,
set @KimApprovedDisposal to 1 for the after-hours import commit. Give Kim the
results to review before running November depreciation posting in Vista.

ROLLBACK executes the configured operations within a transaction, verifies
the results, and rolls back. COMMIT performs the same checks before commit.
Before changing Vista records, this batch copies the EM company 1 rows in the
asset master and depreciation schedule to transaction-protected backup tables.
Save the BackupRunId returned by COMMIT. The recovery script uses that ID and
the saved work keys to reverse that run. ROLLBACK exercises the same copies and
reverts them with its trial changes. Vista audit history is retained.
Recovering this import keeps the completed October disposal in place.

The Calculate sequence comes from EMAssetSetupCalcButton.trc: vspEMAssetTotals,
vspEMDepreciationMain, then vspEMAssetTotals. The captured example was an existing
straight-line asset. Confirm the native inputs, return behavior and transaction
behavior in the Vista test copy.
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;

IF @@TRANCOUNT <> 0 OR (@@OPTIONS & 2) = 2
    THROW 51680, 'Start this batch outside a transaction with IMPLICIT_TRANSACTIONS OFF.', 1;

DECLARE @Action varchar(8) = 'PREVIEW';      -- PREVIEW, ROLLBACK or COMMIT
DECLARE @ExpectedServer sysname = NULL;     -- Exact @@SERVERNAME for ROLLBACK/COMMIT
DECLARE @ExpectedDatabase sysname = NULL;   -- Exact DB_NAME() for ROLLBACK/COMMIT
DECLARE @ExpectedWorkCount int = NULL;      -- WorkCount from preview for this phase
DECLARE @ExpectedWorkKeyHash varbinary(32) = NULL; -- WorkKeyHash from preview, as a 0x literal
DECLARE @BackupSchema sysname = N'dbo';     -- Existing schema for permanent recovery tables
DECLARE @KimApprovedDisposal bit = 0;        -- Required for IMPORT COMMIT

-- Import all 177 rows with blank purchase price and life at $0.00 and one month.
-- MANUAL leaves those rows for manual entry. PENDING pauses the import.
DECLARE @BlankCostPolicy varchar(7) = 'IMPORT'; -- IMPORT, MANUAL or PENDING
DECLARE @BlankCostLife int = 1;
-- Only set to 1 if clipping the three flagged descriptions is approved.
DECLARE @ClipDescriptions bit = 0;

DECLARE @EMCo tinyint = 1;
DECLARE @DisposalMonth date = '20261001';
DECLARE @ImportMonth date = '20261101';
DECLARE @StraightLineFYEM smalldatetime = '20001201'; -- Captured straight-line form value
DECLARE @NewAssetRecalculate char(1) = 'N'; -- Initial calculation; verify in test
-- Set only if needed to match a new asset saved through this Vista build.
DECLARE @ImportUseResidualVal char(1) = NULL;

/* Local Vista mapping. Defaults follow the existing Vista company-conversion
   scripts. The database preview checks them against the connected schema. */
DECLARE @AssetSchema sysname = N'dbo';
DECLARE @AssetObject sysname = N'bEMDP';
DECLARE @AssetMap table (FieldName sysname PRIMARY KEY, ColumnName sysname NULL);
INSERT @AssetMap (FieldName, ColumnName) VALUES
    (N'EMCo', N'EMCo'),
    (N'Equipment', N'Equipment'),
    (N'Asset', N'Asset'),
    (N'Description', N'Description'),
    (N'PurchasePrice', N'PurchasePrice'),
    (N'ResidualValue', N'ResidualValue'),
    (N'DeprMethod', N'DeprMethod'),
    (N'FirstMonth', N'FirstMonth'),
    (N'LifeMonths', N'NoMonthsToDepr'),
    (N'AccumulatedAccount', N'AccumDeprAcct'),
    (N'ExpenseAccount', N'DeprExpAcct'),
    (N'AssetAccount', N'DeprAssetAcct'),
    (N'DisposedMonth', N'MonthDisposed'),
    (N'DeclineFactor', N'DBFactor'),
    (N'TotalDepr', N'TtlToDepr'),
    (N'GLCo', N'GLCo');

-- Use the same physical schedule table for validation, backup and recovery.
DECLARE @ScheduleSchema sysname = N'dbo';
DECLARE @ScheduleObject sysname = N'bEMDS';
DECLARE @ScheduleName nvarchar(517) = QUOTENAME(@ScheduleSchema) + N'.' + QUOTENAME(@ScheduleObject);
DECLARE @ScheduleSelect nvarchar(max) = N'
    SELECT EMCo, Equipment, Asset, [Month] AS DeprMonth,
           AmtToTake AS AmountToTake, AmtTaken AS AmountTaken
    FROM ' + @ScheduleName
    + CASE WHEN @Action = 'PREVIEW' THEN N'' ELSE N' WITH (UPDLOCK,HOLDLOCK)' END
    + N' WHERE EMCo = @EMCo';

IF @Action IS NULL OR @Action NOT IN ('PREVIEW', 'ROLLBACK', 'COMMIT')
    THROW 51682, 'Set @Action to PREVIEW, ROLLBACK or COMMIT.', 1;
IF OBJECT_ID(N'dbo.BIG_EM_Assets_Import', N'U') IS NULL
    THROW 51734, 'Load dbo.BIG_EM_Assets_Import before running either phase.', 1;
IF @BlankCostPolicy IS NULL OR @BlankCostPolicy NOT IN ('PENDING', 'MANUAL', 'IMPORT')
    THROW 51683, 'Set @BlankCostPolicy to PENDING, MANUAL or IMPORT.', 1;
IF @BlankCostLife IS NOT NULL AND @BlankCostLife <> 1
    THROW 51684, 'The proposed default for a blank zero-cost life is one month.', 1;
IF @NewAssetRecalculate IS NULL OR @NewAssetRecalculate NOT IN ('N', 'Y')
    THROW 51710, 'Set the new asset Calculate flag to N or Y.', 1;

DROP TABLE IF EXISTS #T680138Source, #T680138Equipment, #T680138Master,
    #T680138After, #T680138Work, #T680138ScheduleBefore,
    #T680138ScheduleAfter, #T680138ScheduleKeys;
DROP TABLE IF EXISTS #T680138GLAccounts, #T680138Import;

CREATE TABLE #T680138Source
(
    WorkbookRow int NOT NULL UNIQUE,
    EMCo tinyint NOT NULL,
    Equipment nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    Asset nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    Description nvarchar(200) COLLATE DATABASE_DEFAULT NOT NULL,
    PurchasePrice decimal(19,2) NULL,
    ResidualValue decimal(19,2) NULL,
    DeprMethod char(1) COLLATE DATABASE_DEFAULT NOT NULL,
    FirstMonth date NOT NULL,
    LifeMonths int NULL,
    AccumulatedAccount nvarchar(30) COLLATE DATABASE_DEFAULT NOT NULL,
    ExpenseAccount nvarchar(30) COLLATE DATABASE_DEFAULT NOT NULL,
    AssetAccount nvarchar(30) COLLATE DATABASE_DEFAULT NOT NULL,
    PRIMARY KEY (EMCo, Equipment, Asset)
);

-- Take a consistent staging snapshot. All further validation and DML use this copy.
INSERT #T680138Source
    (WorkbookRow, EMCo, Equipment, Asset, Description, PurchasePrice, ResidualValue, DeprMethod,
     FirstMonth, LifeMonths, AccumulatedAccount, ExpenseAccount, AssetAccount)
EXEC sys.sp_executesql N'
    SELECT WorkbookRow, EMCo, Equipment, Asset, Description, PurchasePrice, ResidualValue, DeprMethod,
           FirstMonth, LifeMonths, AccumulatedAccount, ExpenseAccount, AssetAccount
    FROM dbo.BIG_EM_Assets_Import WITH (HOLDLOCK);';

IF (SELECT COUNT(*) FROM #T680138Source) <> 2169
    OR (SELECT COUNT(*) FROM #T680138Source WHERE PurchasePrice IS NULL AND LifeMonths IS NULL) <> 177
    OR EXISTS
    (
        SELECT 1 FROM #T680138Source
        WHERE EMCo <> @EMCo OR FirstMonth <> @ImportMonth OR DeprMethod <> 'S'
           OR (PurchasePrice IS NULL AND LifeMonths IS NOT NULL)
           OR (PurchasePrice IS NOT NULL AND (LifeMonths IS NULL OR LifeMonths <= 0))
           OR PurchasePrice < 0 OR ResidualValue <> 0
    )
    THROW 51685, 'Workbook data does not match the reviewed ticket totals and fields.', 1;

SELECT @@SERVERNAME AS CurrentServer, DB_NAME() AS CurrentDatabase, @EMCo AS EMCo, 'IMPORT' AS Phase, @Action AS Action,
       @DisposalMonth AS DisposalMonth, @ImportMonth AS ImportMonth, N'dbo.BIG_EM_Assets_Import' AS WorkbookStagingTable,
       (SELECT COUNT(*) FROM #T680138Source) AS WorkbookRows,
       (SELECT COUNT(*) FROM #T680138Source WHERE PurchasePrice IS NULL) AS MissingPriceAndLife,
       (SELECT COUNT(*) FROM #T680138Source WHERE LEN(Description) > 60) AS OverlengthDescriptions;

SELECT WorkbookRow, Equipment, Asset, Description,
       PurchasePrice AS WorkbookPurchasePrice, LifeMonths AS WorkbookLifeMonths,
       CASE WHEN PurchasePrice IS NOT NULL OR @BlankCostPolicy = 'IMPORT' THEN 1 ELSE 0 END AS InImportScope,
       CASE WHEN PurchasePrice IS NOT NULL OR @BlankCostPolicy = 'IMPORT'
            THEN COALESCE(PurchasePrice, 0) END AS ImportPurchasePrice,
       CASE WHEN PurchasePrice IS NOT NULL OR @BlankCostPolicy = 'IMPORT'
            THEN COALESCE(LifeMonths, @BlankCostLife) END AS ImportLifeMonths,
       CASE WHEN LEN(Description) > 60 THEN 1 ELSE 0 END AS NeedsDescriptionReview
FROM #T680138Source
WHERE PurchasePrice IS NULL OR LEN(Description) > 60
ORDER BY WorkbookRow;

DECLARE @MasterName nvarchar(517) = QUOTENAME(@AssetSchema) + N'.' + QUOTENAME(@AssetObject);
DECLARE @MasterId int = OBJECT_ID(@MasterName);
IF COL_LENGTH(@MasterName, N'MonthDisposed') IS NULL AND COL_LENGTH(@MasterName, N'MthDisposed') IS NOT NULL
    UPDATE @AssetMap SET ColumnName = N'MthDisposed' WHERE FieldName = N'DisposedMonth' AND ColumnName = N'MonthDisposed';
IF @Action = 'PREVIEW'
BEGIN
    -- Columns, defaults and candidate triggers for EMDP/EMDS and their bases.
    SELECT SCHEMA_NAME(o.schema_id) AS SchemaName, o.name AS ObjectName,
           o.type_desc, c.column_id, c.name AS ColumnName, TYPE_NAME(c.user_type_id) AS TypeName,
           c.max_length, c.precision, c.scale, c.is_nullable, c.is_computed, c.is_identity,
           OBJECT_DEFINITION(c.default_object_id) AS DefaultDefinition
    FROM sys.objects AS o
    LEFT JOIN sys.columns AS c ON c.object_id = o.object_id
    WHERE o.name IN (N'EMDP', N'bEMDP', N'EMDS', N'bEMDS', N'bEMEM', N'bEMCO') OR o.object_id = @MasterId
    ORDER BY SchemaName, ObjectName, c.column_id;

    SELECT OBJECT_SCHEMA_NAME(o.object_id) AS SchemaName, o.name, o.type_desc,
           OBJECT_NAME(t.parent_id) AS TriggerParent, m.definition
    FROM sys.objects AS o
    JOIN sys.sql_modules AS m ON m.object_id = o.object_id
    LEFT JOIN sys.triggers AS t ON t.object_id = o.object_id
    WHERE o.name IN (N'EMDP', N'bEMDP', N'EMDS', N'bEMDS') OR o.object_id = @MasterId
       OR o.name IN (N'vspEMAssetTotals', N'vspEMDepreciationMain')
       OR OBJECT_NAME(t.parent_id) IN (N'EMDP', N'bEMDP', N'EMDS', N'bEMDS')
       OR t.parent_id = @MasterId
       OR (o.type = 'P' AND (m.definition LIKE N'%EMDS%' OR m.definition LIKE N'%MthDisposed%'))
    ORDER BY SchemaName, o.name;

    SELECT OBJECT_NAME(p.object_id) AS ProcedureName, p.parameter_id, p.name,
           TYPE_NAME(p.user_type_id) AS TypeName, p.max_length, p.precision, p.scale, p.is_output
    FROM sys.parameters AS p
    WHERE p.object_id IN (OBJECT_ID(N'dbo.vspEMAssetTotals'), OBJECT_ID(N'dbo.vspEMDepreciationMain'))
    ORDER BY ProcedureName, p.parameter_id;
END;

IF @MasterId IS NULL OR OBJECT_ID(@ScheduleName, N'U') IS NULL
    OR EXISTS
    (
        SELECT 1 FROM @AssetMap AS m
        WHERE NOT EXISTS
        (
            SELECT 1 FROM sys.columns AS c
            WHERE c.object_id = @MasterId AND c.name = m.ColumnName
        )
    )
BEGIN
    IF @Action <> 'PREVIEW'
        THROW 51686, 'Set the verified asset object, field mapping, and schedule SELECT first.', 1;
    PRINT 'Workbook preview complete. Configure the Vista asset and schedule mapping for a database preview.';
    RETURN;
END;

IF EXISTS (SELECT 1 FROM @AssetMap GROUP BY ColumnName HAVING COUNT(*) > 1)
    THROW 51687, 'Each asset field must map to a distinct local column.', 1;

IF @Action <> 'PREVIEW'
BEGIN
    IF @@SERVERNAME IS NULL OR @ExpectedServer IS NULL OR @ExpectedServer <> @@SERVERNAME
        THROW 51728, 'Set @ExpectedServer to the exact Vista SQL instance from the reviewed preview.', 1;
    IF @ExpectedDatabase IS NULL OR @ExpectedDatabase <> DB_NAME()
        THROW 51688, 'Set @ExpectedDatabase to the connected Vista database name.', 1;
    IF @ExpectedWorkCount IS NULL OR @ExpectedWorkCount < 0
        THROW 51689, 'Set @ExpectedWorkCount from the database preview for this phase.', 1;
    IF @ExpectedWorkKeyHash IS NULL OR DATALENGTH(@ExpectedWorkKeyHash) <> 32
        THROW 51729, 'Set @ExpectedWorkKeyHash to the full 0x value from the reviewed phase preview.', 1;
    IF OBJECT_ID(N'dbo.vspEMAssetTotals', N'P') IS NULL OR OBJECT_ID(N'dbo.vspEMDepreciationMain', N'P') IS NULL
        THROW 51690, 'The traced Calculate procedures are unavailable in the connected database.', 1;
    IF OBJECT_ID(@MasterName, N'U') IS NULL OR SCHEMA_ID(@BackupSchema) IS NULL
        THROW 51726, 'For recovery, map the asset master to its physical table and choose an existing backup schema.', 1;
    IF @Action = 'COMMIT' AND @KimApprovedDisposal = 0
        THROW 51691, 'Kim must review the committed disposition before import commit.', 1;
    IF @BlankCostPolicy = 'PENDING'
        THROW 51692, 'Resolve the 177 missing-cost rows before running the import.', 1;
END;

IF COL_LENGTH(N'dbo.bEMEM', N'EMCo') IS NULL OR COL_LENGTH(N'dbo.bEMEM', N'Equipment') IS NULL
    OR COL_LENGTH(N'dbo.bEMCO', N'EMCo') IS NULL OR COL_LENGTH(N'dbo.bEMCO', N'GLCo') IS NULL
BEGIN
    IF @Action <> 'PREVIEW' THROW 51712, 'Validate the required Vista lookup columns first.', 1;
    PRINT 'Workbook preview complete. A required Vista lookup is unavailable.';
    RETURN;
END;

-- Vista equipment can use leading-space padding. Use the stored key exactly,
-- and leave ambiguous or missing workbook keys visible in the preview.
CREATE TABLE #T680138Equipment
(
    SourceEquipment nvarchar(60) COLLATE DATABASE_DEFAULT PRIMARY KEY,
    VistaEquipment nvarchar(60) COLLATE DATABASE_DEFAULT NULL,
    MatchCount int NOT NULL
);
INSERT #T680138Equipment EXEC sys.sp_executesql N'
    SELECT s.Equipment, MIN(e.Equipment), COUNT(e.Equipment)
    FROM (SELECT DISTINCT Equipment FROM #T680138Source) AS s
    LEFT JOIN dbo.bEMEM AS e ON e.EMCo = @EMCo AND LTRIM(RTRIM(e.Equipment)) = s.Equipment
    GROUP BY s.Equipment;', N'@EMCo tinyint', @EMCo;

-- Share verified equipment aliases between phases so disposal protects the same
-- incoming asset keys used by import. Try an alias only when the exact key is missing.
EXEC sys.sp_executesql N'
    UPDATE m SET VistaEquipment = a.VistaEquipment, MatchCount = a.MatchCount
    FROM #T680138Equipment AS m
    JOIN (VALUES (N''BR-GPS-030'', N''BRGPS-030''), (N''BR-GPS-031'', N''BRGPS-031''))
        AS f (WorkbookEquipment, FormattedEquipment) ON f.WorkbookEquipment = m.SourceEquipment
    CROSS APPLY (
        SELECT MIN(e.Equipment) AS VistaEquipment, COUNT(*) AS MatchCount
        FROM dbo.bEMEM AS e
        WHERE e.EMCo = @EMCo AND LTRIM(RTRIM(e.Equipment)) = f.FormattedEquipment
    ) AS a
    WHERE m.MatchCount = 0;', N'@EMCo tinyint', @EMCo;

SELECT s.WorkbookRow, s.Equipment AS WorkbookEquipment, s.Asset, e.MatchCount
FROM #T680138Source AS s
JOIN #T680138Equipment AS e ON e.SourceEquipment = s.Equipment
WHERE e.MatchCount <> 1
ORDER BY s.WorkbookRow;

IF EXISTS (SELECT 1 FROM #T680138Equipment WHERE MatchCount > 1) AND @Action <> 'PREVIEW'
    THROW 51713, 'Some workbook equipment codes match multiple Vista keys. Review the equipment matches.', 1;

UPDATE s SET Equipment = e.VistaEquipment
FROM #T680138Source AS s
JOIN #T680138Equipment AS e ON e.SourceEquipment = s.Equipment AND e.MatchCount = 1;

DECLARE @GLCo tinyint;
EXEC sys.sp_executesql N'SELECT @GLCo = GLCo FROM dbo.bEMCO WHERE EMCo = @EMCo;',
     N'@EMCo tinyint,@GLCo tinyint OUTPUT', @EMCo, @GLCo OUTPUT;

DECLARE @AddUseResidualVal bit = CASE WHEN @ImportUseResidualVal IS NULL THEN 0 ELSE 1 END;
IF @Action <> 'PREVIEW'
BEGIN
    IF @GLCo IS NULL THROW 51714, 'No GL company is configured for the Vista EM company.', 1;
    IF @AddUseResidualVal = 1 AND COL_LENGTH(@MasterName, N'UseResidualVal') IS NULL
        THROW 51715, 'The mapped asset table does not expose the optional UseResidualVal field.', 1;
    IF @AddUseResidualVal = 0 AND EXISTS
    (
        SELECT 1 FROM sys.columns
        WHERE object_id = @MasterId AND name = N'UseResidualVal' AND is_nullable = 0 AND default_object_id = 0
    ) THROW 51716, 'Set @ImportUseResidualVal to the value used by a new asset in this Vista build.', 1;
END;

DECLARE @DescriptionLimit int;
SELECT @DescriptionLimit = CASE
    WHEN c.max_length = -1 THEN 60
    WHEN TYPE_NAME(c.system_type_id) IN (N'nchar', N'nvarchar') AND c.max_length < 120 THEN c.max_length / 2
    WHEN TYPE_NAME(c.system_type_id) IN (N'char', N'varchar') AND c.max_length < 60 THEN c.max_length
    ELSE 60 END
FROM sys.columns AS c
JOIN @AssetMap AS m ON m.ColumnName = c.name AND m.FieldName = N'Description'
WHERE c.object_id = @MasterId;

SELECT WorkbookRow, EMCo, Equipment, Asset,
       CASE WHEN @ClipDescriptions = 1 THEN LEFT(Description, @DescriptionLimit) ELSE Description END AS Description,
       COALESCE(PurchasePrice, 0) AS PurchasePrice,
       COALESCE(ResidualValue, 0) AS ResidualValue,
       DeprMethod, FirstMonth, COALESCE(LifeMonths, @BlankCostLife) AS LifeMonths,
       AccumulatedAccount, ExpenseAccount, AssetAccount,
       CAST(NULL AS date) AS DisposedMonth,
       CAST(1 AS decimal(19,8)) AS DeclineFactor,
       COALESCE(PurchasePrice, 0) - COALESCE(ResidualValue, 0) AS TotalDepr,
       @GLCo AS GLCo
INTO #T680138Import
FROM #T680138Source
WHERE PurchasePrice IS NOT NULL OR @BlankCostPolicy = 'IMPORT';

IF @GLCo IS NOT NULL
BEGIN
    IF COL_LENGTH(N'dbo.bGLAC', N'GLCo') IS NULL OR COL_LENGTH(N'dbo.bGLAC', N'GLAcct') IS NULL
        THROW 51717, 'The Vista GL account lookup columns are unavailable.', 1;

    CREATE TABLE #T680138GLAccounts
    (
        SourceAccount nvarchar(30) COLLATE DATABASE_DEFAULT PRIMARY KEY,
        VistaAccount nvarchar(30) COLLATE DATABASE_DEFAULT NULL,
        MatchCount int NOT NULL
    );
    -- Vista stores unsegmented GL accounts such as 16000 as 16000. followed by padding.
    -- Prefer the exact account, then try the period only for five-digit workbook codes.
    INSERT #T680138GLAccounts EXEC sys.sp_executesql N'
        SELECT s.SourceAccount,
               COALESCE(exact.VistaAccount, formatted.VistaAccount),
               COALESCE(NULLIF(exact.MatchCount, 0), formatted.MatchCount)
        FROM (SELECT AccumulatedAccount AS SourceAccount FROM #T680138Import
              UNION SELECT ExpenseAccount FROM #T680138Import
              UNION SELECT AssetAccount FROM #T680138Import) AS s
        CROSS APPLY (
            SELECT MIN(a.GLAcct) AS VistaAccount, COUNT(*) AS MatchCount
            FROM dbo.bGLAC AS a
            WHERE a.GLCo = @GLCo AND LTRIM(RTRIM(a.GLAcct)) = s.SourceAccount
        ) AS exact
        CROSS APPLY (
            SELECT MIN(a.GLAcct) AS VistaAccount, COUNT(*) AS MatchCount
            FROM dbo.bGLAC AS a
            WHERE exact.MatchCount = 0 AND a.GLCo = @GLCo
              AND s.SourceAccount COLLATE Latin1_General_100_BIN2 LIKE N''[0-9][0-9][0-9][0-9][0-9]''
              AND LTRIM(RTRIM(a.GLAcct)) = s.SourceAccount + N''.''
        ) AS formatted;', N'@GLCo tinyint', @GLCo;

    SELECT @GLCo AS GLCo, SourceAccount, MatchCount,
           CASE WHEN MatchCount = 1 THEN VistaAccount END AS VistaAccount
    FROM #T680138GLAccounts
    WHERE @Action = 'PREVIEW' OR MatchCount <> 1
    ORDER BY SourceAccount;
    IF @Action <> 'PREVIEW' AND EXISTS (SELECT 1 FROM #T680138GLAccounts WHERE MatchCount <> 1)
        THROW 51718, 'A workbook GL account is missing or ambiguous in the configured GL company.', 1;

    UPDATE i SET AccumulatedAccount = COALESCE(a.VistaAccount, i.AccumulatedAccount),
                 ExpenseAccount = COALESCE(e.VistaAccount, i.ExpenseAccount),
                 AssetAccount = COALESCE(g.VistaAccount, i.AssetAccount)
    FROM #T680138Import AS i
    LEFT JOIN #T680138GLAccounts AS a ON a.SourceAccount = i.AccumulatedAccount AND a.MatchCount = 1
    LEFT JOIN #T680138GLAccounts AS e ON e.SourceAccount = i.ExpenseAccount AND e.MatchCount = 1
    LEFT JOIN #T680138GLAccounts AS g ON g.SourceAccount = i.AssetAccount AND g.MatchCount = 1;
END;

CREATE TABLE #T680138Master
(
    EMCo tinyint NOT NULL,
    Equipment nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    Asset nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    Description nvarchar(200) COLLATE DATABASE_DEFAULT NULL,
    PurchasePrice decimal(28,8) NULL,
    ResidualValue decimal(28,8) NULL,
    DeprMethod char(1) COLLATE DATABASE_DEFAULT NULL,
    FirstMonth date NULL,
    LifeMonths int NULL,
    AccumulatedAccount nvarchar(30) COLLATE DATABASE_DEFAULT NULL,
    ExpenseAccount nvarchar(30) COLLATE DATABASE_DEFAULT NULL,
    AssetAccount nvarchar(30) COLLATE DATABASE_DEFAULT NULL,
    DisposedMonth date NULL,
    DeclineFactor decimal(19,8) NULL,
    TotalDepr decimal(28,8) NULL,
    GLCo tinyint NULL,
    PRIMARY KEY (EMCo, Equipment, Asset)
);

SELECT TOP (0) * INTO #T680138After FROM #T680138Master;
SELECT TOP (0) EMCo, Equipment, Asset INTO #T680138Work FROM #T680138Master;
SELECT TOP (0) EMCo, Equipment, Asset INTO #T680138ScheduleKeys FROM #T680138Master;

CREATE TABLE #T680138ScheduleBefore
(
    EMCo tinyint NOT NULL,
    Equipment nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    Asset nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    DeprMonth date NOT NULL,
    AmountToTake decimal(28,8) NULL,
    AmountTaken decimal(28,8) NULL,
    PRIMARY KEY (EMCo, Equipment, Asset, DeprMonth)
);

SELECT TOP (0) * INTO #T680138ScheduleAfter FROM #T680138ScheduleBefore;

-- Replace only known field tokens with quoted catalog column names.
DECLARE @ColumnList nvarchar(max) = N'{EMCo},{Equipment},{Asset},{Description},{PurchasePrice},'
    + N'{ResidualValue},{DeprMethod},{FirstMonth},{LifeMonths},{AccumulatedAccount},'
    + N'{ExpenseAccount},{AssetAccount},{DisposedMonth}';
DECLARE @TotalDeprColumn sysname = (SELECT ColumnName FROM @AssetMap WHERE FieldName = N'TotalDepr');
DECLARE @WriteTotalDepr bit = CASE WHEN COLUMNPROPERTY(@MasterId, @TotalDeprColumn, N'IsComputed') = 1 THEN 0 ELSE 1 END;
DECLARE @MasterRead nvarchar(max) = N'SELECT ' + @ColumnList + N',{DeclineFactor},{TotalDepr},{GLCo} FROM ' + @MasterName
    + CASE WHEN @Action = 'PREVIEW' THEN N'' ELSE N' WITH (UPDLOCK,HOLDLOCK)' END
    + N' WHERE {EMCo} = @EMCo;';
DECLARE @ImportWrite nvarchar(max) = N'INSERT ' + @MasterName + N' (' + @ColumnList + N',{DeclineFactor},{GLCo}'
    + CASE WHEN @WriteTotalDepr = 1 THEN N',{TotalDepr}' ELSE N'' END
    + CASE WHEN @AddUseResidualVal = 1 THEN N',[UseResidualVal]' ELSE N'' END + N')'
    + N' SELECT i.EMCo,i.Equipment,i.Asset,i.Description,i.PurchasePrice,i.ResidualValue,'
    + N' i.DeprMethod,i.FirstMonth,i.LifeMonths,i.AccumulatedAccount,i.ExpenseAccount,i.AssetAccount,i.DisposedMonth,i.DeclineFactor,i.GLCo'
    + CASE WHEN @WriteTotalDepr = 1 THEN N',i.TotalDepr' ELSE N'' END
    + CASE WHEN @AddUseResidualVal = 1 THEN N',@UseResidualVal' ELSE N'' END
    + N' FROM #T680138Import AS i JOIN #T680138Work AS w'
    + N' ON i.EMCo = w.EMCo AND i.Equipment = w.Equipment AND i.Asset = w.Asset;';
DECLARE @FieldName sysname, @ColumnName sysname, @Token nvarchar(130);
DECLARE map_fields CURSOR LOCAL FAST_FORWARD FOR SELECT FieldName, ColumnName FROM @AssetMap;
OPEN map_fields;
FETCH NEXT FROM map_fields INTO @FieldName, @ColumnName;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @Token = N'{' + @FieldName + N'}';
    SET @MasterRead = REPLACE(@MasterRead, @Token, QUOTENAME(@ColumnName));
    SET @ImportWrite = REPLACE(@ImportWrite, @Token, QUOTENAME(@ColumnName));
    FETCH NEXT FROM map_fields INTO @FieldName, @ColumnName;
END;
CLOSE map_fields;
DEALLOCATE map_fields;

DECLARE @ScheduleRead nvarchar(max) = N'
    SELECT s.EMCo, s.Equipment, s.Asset, CONVERT(date,s.DeprMonth), s.AmountToTake, s.AmountTaken
    FROM (' + @ScheduleSelect + N') AS s
    JOIN #T680138ScheduleKeys AS k ON k.EMCo = s.EMCo
         AND k.Equipment = s.Equipment AND k.Asset = s.Asset
    WHERE s.EMCo = @EMCo;';

DECLARE @LockResource nvarchar(255) = N'ENTACT:EM-Asset-Setup:680138:1';
DECLARE @BackupRunId uniqueidentifier;
DECLARE @BackupPrefix nvarchar(200);
DECLARE @ReplaceSample bit = 0;
DECLARE @SampleEquipment nvarchar(60) = N'9999999999';
DECLARE @SampleAsset nvarchar(60) = N'500046';

BEGIN TRY
    IF @Action <> 'PREVIEW'
    BEGIN
        BEGIN TRANSACTION;
        DECLARE @LockResult int;
        EXEC @LockResult = sys.sp_getapplock @Resource = @LockResource,
             @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0 THROW 51693, 'Could not obtain the ticket run lock.', 1;
    END;

    INSERT #T680138Master EXEC sys.sp_executesql @MasterRead, N'@EMCo tinyint', @EMCo;

    INSERT #T680138ScheduleKeys (EMCo, Equipment, Asset)
    SELECT EMCo, Equipment, Asset FROM #T680138Work
    UNION
    SELECT a.EMCo, a.Equipment, a.Asset
    FROM #T680138Master AS a
    WHERE a.DisposedMonth >= @DisposalMonth
      AND NOT EXISTS (SELECT 1 FROM #T680138Source AS s WHERE s.EMCo = a.EMCo
                        AND s.Equipment = a.Equipment AND s.Asset = a.Asset)
    UNION
    SELECT EMCo, Equipment, Asset FROM #T680138Import
    ;

    INSERT #T680138ScheduleBefore EXEC sys.sp_executesql @ScheduleRead, N'@EMCo tinyint', @EMCo;

    -- Replace only the approved, unposted sample whose other settings match the workbook.
    IF @EMCo = 1 AND @MasterId = OBJECT_ID(N'dbo.bEMDP', N'U') AND @ScheduleName = N'[dbo].[bEMDS]'
       AND EXISTS
       (
           SELECT 1
           FROM #T680138Master AS a
           JOIN #T680138Import AS i ON i.EMCo = a.EMCo AND i.Equipment = a.Equipment AND i.Asset = a.Asset
           WHERE i.WorkbookRow = 58 AND a.Equipment = @SampleEquipment AND a.Asset = @SampleAsset
             AND a.Description = N'Computer - MS Surface Pro' AND a.FirstMonth = @ImportMonth
             AND NOT EXISTS
             (
                 SELECT i.PurchasePrice,i.ResidualValue,i.DeprMethod,i.FirstMonth,i.LifeMonths,
                        i.AccumulatedAccount,i.ExpenseAccount,i.AssetAccount,i.DisposedMonth,i.TotalDepr,i.GLCo
                 EXCEPT
                 SELECT a.PurchasePrice,a.ResidualValue,a.DeprMethod,a.FirstMonth,a.LifeMonths,
                        a.AccumulatedAccount,a.ExpenseAccount,a.AssetAccount,a.DisposedMonth,a.TotalDepr,a.GLCo
             )
       )
       AND NOT EXISTS
       (
           SELECT 1 FROM dbo.bEMDP AS a
           WHERE a.EMCo = @EMCo AND a.Equipment = @SampleEquipment AND a.Asset = @SampleAsset
             AND (a.UniqueAttchID IS NOT NULL OR NULLIF(LTRIM(RTRIM(a.Notes)), '') IS NOT NULL
                  OR COALESCE(a.SalePrice,0) <> 0 OR a.DateDisposed IS NOT NULL
                  OR a.DeprStartDate IS NOT NULL OR COALESCE(a.UseResidualVal,'') <> 'N')
       )
       AND NOT EXISTS
       (
           SELECT 1 FROM dbo.bEMDS AS s
           WHERE s.EMCo = @EMCo AND s.Equipment = @SampleEquipment AND s.Asset = @SampleAsset
             AND (COALESCE(s.AmtTaken,0) <> 0 OR s.UniqueAttchID IS NOT NULL)
       )
    BEGIN
        SET @ReplaceSample = 1;
    END;

    INSERT #T680138Work (EMCo, Equipment, Asset)
    SELECT i.EMCo, i.Equipment, i.Asset
    FROM #T680138Import AS i
    WHERE (@ReplaceSample = 1 AND i.WorkbookRow = 58)
       OR NOT EXISTS (SELECT 1 FROM #T680138Master AS a WHERE a.EMCo = i.EMCo
                      AND a.Equipment = i.Equipment AND a.Asset = i.Asset);

    DECLARE @WorkCount int = (SELECT COUNT(*) FROM #T680138Work);
    -- Ordered JSON preserves key boundaries, spelling, and padding when hashing.
    DECLARE @WorkKeyJson nvarchar(max) =
    (
        SELECT EMCo, Equipment, Asset
             , CASE WHEN @ReplaceSample = 1 AND Equipment = @SampleEquipment AND Asset = @SampleAsset
                    THEN 'REPLACE' ELSE 'INSERT' END AS PlannedAction
        FROM #T680138Work
        ORDER BY EMCo, Equipment COLLATE Latin1_General_100_BIN2, Asset COLLATE Latin1_General_100_BIN2
        FOR JSON PATH
    );
    -- Bind approval to the staging values this phase actually uses as well as the work keys.
    DECLARE @SourceJson nvarchar(max) =
    (
        SELECT WorkbookRow, EMCo, Equipment, Asset, Description, PurchasePrice, ResidualValue, DeprMethod,
               FirstMonth, LifeMonths, AccumulatedAccount, ExpenseAccount, AssetAccount,
               DisposedMonth, DeclineFactor, TotalDepr, GLCo
        FROM #T680138Import
        ORDER BY WorkbookRow
        FOR JSON PATH
    );
    DECLARE @WorkKeyHash varbinary(32) = HASHBYTES('SHA2_256',
        CONCAT(N'[', COALESCE(@WorkKeyJson, N'[]'), N',', COALESCE(@SourceJson, N'[]'), N']'));
    SELECT 'IMPORT' AS Phase, @WorkCount AS WorkCount, CONVERT(varchar(66), @WorkKeyHash, 1) AS WorkKeyHash,
           @WorkCount - CONVERT(int, @ReplaceSample) AS NewAssetCount,
           CONVERT(int, @ReplaceSample) AS SampleReplacementCount, @BlankCostPolicy AS BlankCostPolicy,
           (SELECT COUNT(*) FROM #T680138Import) AS WorkbookRowsInImportScope;

    SELECT i.*, CASE WHEN @ReplaceSample = 1 AND i.WorkbookRow = 58 THEN 'REPLACE'
                     WHEN w.EMCo IS NULL THEN 'EXISTS' ELSE 'INSERT' END AS PlannedAction
    FROM #T680138Import AS i
    LEFT JOIN #T680138Work AS w ON w.EMCo = i.EMCo AND w.Equipment = i.Equipment AND w.Asset = i.Asset
    ORDER BY i.WorkbookRow;

    DECLARE @ConflictCount int = 0;
    DECLARE @LegacyNovemberCount int = 0;
    SELECT @ConflictCount = COUNT(*)
    FROM #T680138Import AS i
    JOIN #T680138Master AS a ON a.EMCo = i.EMCo AND a.Equipment = i.Equipment AND a.Asset = i.Asset
    WHERE NOT (@ReplaceSample = 1 AND i.WorkbookRow = 58)
      AND EXISTS
    (
        SELECT i.Description,i.PurchasePrice,i.ResidualValue,i.DeprMethod,i.FirstMonth,i.LifeMonths,
               i.AccumulatedAccount,i.ExpenseAccount,i.AssetAccount,i.DisposedMonth,i.TotalDepr,i.GLCo
        EXCEPT
        SELECT a.Description,a.PurchasePrice,a.ResidualValue,a.DeprMethod,a.FirstMonth,a.LifeMonths,
               a.AccumulatedAccount,a.ExpenseAccount,a.AssetAccount,a.DisposedMonth,a.TotalDepr,a.GLCo
    );

    SELECT @LegacyNovemberCount = COUNT(*)
    FROM #T680138ScheduleBefore AS s
    JOIN #T680138Master AS a ON a.EMCo = s.EMCo AND a.Equipment = s.Equipment AND a.Asset = s.Asset
    WHERE a.DisposedMonth > @DisposalMonth AND s.DeprMonth = @ImportMonth
      AND COALESCE(s.AmountToTake,0) <> COALESCE(s.AmountTaken,0)
      AND NOT EXISTS (SELECT 1 FROM #T680138Source AS i WHERE i.EMCo = a.EMCo
                      AND i.Equipment = a.Equipment AND i.Asset = a.Asset);

    SELECT @ConflictCount AS ExistingWorkbookKeyConflicts,
           @LegacyNovemberCount AS LegacyAssetsWithNovemberDepreciationDue,
           (SELECT COUNT(*) FROM #T680138Master AS a WHERE a.DisposedMonth IS NULL
            AND NOT EXISTS (SELECT 1 FROM #T680138Source AS s WHERE s.EMCo = a.EMCo
                            AND s.Equipment = a.Equipment AND s.Asset = a.Asset)) AS LegacyBlankDisposals;

    IF @Action = 'PREVIEW' RETURN;
    IF @WorkCount <> @ExpectedWorkCount
        THROW 51694, 'The actual work count differs from preview. Review the current candidate list.', 1;
    IF @WorkKeyHash IS NULL OR @WorkKeyHash <> @ExpectedWorkKeyHash
        THROW 51730, 'The asset keys or staged values differ from the approved preview. Review a fresh preview.', 1;

    BEGIN
        IF @ConflictCount > 0
            THROW 51697, 'An existing workbook key has different asset settings. Resolve the conflict before import.', 1;
        IF @LegacyNovemberCount > 0
            THROW 51709, 'A legacy asset already disposed in a later period has November depreciation due. Review with Kim.', 1;
        IF EXISTS (SELECT 1 FROM #T680138Import WHERE LEN(Description) > @DescriptionLimit)
            THROW 51698, 'Resolve the flagged descriptions before import.', 1;
        IF EXISTS (SELECT 1 FROM #T680138Import AS i JOIN #T680138Equipment AS e ON e.SourceEquipment = i.Equipment
                   WHERE e.MatchCount = 0)
            THROW 51720, 'An import asset has no matching equipment in the Vista company.', 1;
        IF EXISTS (SELECT 1 FROM #T680138Master AS a WHERE a.DisposedMonth IS NULL
                   AND NOT EXISTS (SELECT 1 FROM #T680138Source AS s WHERE s.EMCo = a.EMCo
                                   AND s.Equipment = a.Equipment AND s.Asset = a.Asset))
            THROW 51699, 'Legacy assets still have blank disposal months. Finish the disposition phase first.', 1;
        IF EXISTS
        (
            SELECT 1 FROM #T680138ScheduleBefore AS s
            JOIN #T680138Master AS a ON a.EMCo = s.EMCo AND a.Equipment = s.Equipment AND a.Asset = s.Asset
            WHERE a.DisposedMonth = @DisposalMonth AND s.DeprMonth > @DisposalMonth
        ) THROW 51700, 'An October disposal still has future schedule rows. Review disposal before importing.', 1;
        IF EXISTS
        (
            SELECT 1 FROM #T680138ScheduleBefore AS s
            JOIN #T680138Work AS w ON w.EMCo = s.EMCo AND w.Equipment = s.Equipment AND w.Asset = s.Asset
            WHERE NOT (@ReplaceSample = 1 AND s.Equipment = @SampleEquipment AND s.Asset = @SampleAsset)
        ) THROW 51727, 'A new asset key already has a schedule. Review the key before importing.', 1;
    END;

    -- The two Company 1 table copies, work keys, and after images commit with
    -- the phase. A failed phase rolls back both the copies and the changes.
    DECLARE @BackupRunTable nvarchar(300), @BackupKeys nvarchar(300),
            @AssetBefore nvarchar(300), @ScheduleBefore nvarchar(300),
            @AssetAfter nvarchar(300), @ScheduleAfter nvarchar(300);
    DECLARE @MasterEMCoColumn sysname = (SELECT ColumnName FROM @AssetMap WHERE FieldName = N'EMCo');
    DECLARE @MasterEquipmentColumn sysname = (SELECT ColumnName FROM @AssetMap WHERE FieldName = N'Equipment');
    DECLARE @MasterAssetColumn sysname = (SELECT ColumnName FROM @AssetMap WHERE FieldName = N'Asset');
    DECLARE @MasterDisposalColumn sysname = (SELECT ColumnName FROM @AssetMap WHERE FieldName = N'DisposedMonth');
    DECLARE @MasterWorkJoin nvarchar(max) = N'k.EMCo = a.' + QUOTENAME(@MasterEMCoColumn)
        + N' AND k.Equipment = a.' + QUOTENAME(@MasterEquipmentColumn)
        + N' AND k.Asset = a.' + QUOTENAME(@MasterAssetColumn);
    IF @WorkCount > 0
    BEGIN
        SET @BackupRunId = NEWID();
        SET @BackupPrefix = N'zzT680138_' + REPLACE(CONVERT(nvarchar(36), @BackupRunId), N'-', N'');
        SET @BackupRunTable = QUOTENAME(@BackupSchema) + N'.' + QUOTENAME(@BackupPrefix + N'_Run');
        SET @BackupKeys = QUOTENAME(@BackupSchema) + N'.' + QUOTENAME(@BackupPrefix + N'_Keys');
        SET @AssetBefore = QUOTENAME(@BackupSchema) + N'.' + QUOTENAME(@BackupPrefix + N'_EMDP_Before');
        SET @ScheduleBefore = QUOTENAME(@BackupSchema) + N'.' + QUOTENAME(@BackupPrefix + N'_EMDS_Before');
        SET @AssetAfter = QUOTENAME(@BackupSchema) + N'.' + QUOTENAME(@BackupPrefix + N'_EMDP_After');
        SET @ScheduleAfter = QUOTENAME(@BackupSchema) + N'.' + QUOTENAME(@BackupPrefix + N'_EMDS_After');

        DECLARE @BackupSql nvarchar(max) = N'
            SELECT @RunId AS RunId, DB_NAME() AS SourceDatabase, @Phase AS Phase,
                   @EMCo AS EMCo, @DisposalMonth AS DisposalMonth, @WorkCount AS WorkCount, @ReplaceSample AS ReplaceSample,
                   @AssetSchema AS AssetSchema, @AssetObject AS AssetObject,
                   @ScheduleSchema AS ScheduleSchema, @ScheduleObject AS ScheduleObject,
                   @MasterEMCoColumn AS MasterEMCoColumn, @MasterEquipmentColumn AS MasterEquipmentColumn,
                   @MasterAssetColumn AS MasterAssetColumn, @MasterDisposalColumn AS MasterDisposalColumn,
                   SYSUTCDATETIME() AS StartedUtc, CAST(NULL AS datetime2(7)) AS CompletedUtc,
                   CAST(NULL AS datetime2(7)) AS RecoveredUtc
            INTO ' + @BackupRunTable + N';
            SELECT EMCo, Equipment, Asset INTO ' + @BackupKeys + N' FROM #T680138Work;
            SELECT a.* INTO ' + @AssetBefore + N'
            FROM ' + @MasterName + N' AS a WITH (HOLDLOCK)
            WHERE a.' + QUOTENAME(@MasterEMCoColumn) + N' = @EMCo;
            SELECT s.* INTO ' + @ScheduleBefore + N'
            FROM ' + @ScheduleName + N' AS s WITH (UPDLOCK,HOLDLOCK) WHERE s.EMCo = @EMCo;';
        DECLARE @BackupParams nvarchar(750) = N'@RunId uniqueidentifier,@Phase varchar(7),@EMCo tinyint,
            @DisposalMonth date,@WorkCount int,@ReplaceSample bit,@AssetSchema sysname,@AssetObject sysname,
            @ScheduleSchema sysname,@ScheduleObject sysname,@MasterEMCoColumn sysname,
            @MasterEquipmentColumn sysname,@MasterAssetColumn sysname,@MasterDisposalColumn sysname';
        EXEC sys.sp_executesql @BackupSql, @BackupParams, @BackupRunId, N'IMPORT',
             @EMCo, @DisposalMonth, @WorkCount, @ReplaceSample, @AssetSchema, @AssetObject, @ScheduleSchema,
             @ScheduleObject, @MasterEMCoColumn, @MasterEquipmentColumn, @MasterAssetColumn, @MasterDisposalColumn;

        IF @ReplaceSample = 1
        BEGIN
            DELETE FROM dbo.bEMDS
            WHERE EMCo = @EMCo AND Equipment = @SampleEquipment AND Asset = @SampleAsset;
            DELETE FROM dbo.bEMDP
            WHERE EMCo = @EMCo AND Equipment = @SampleEquipment AND Asset = @SampleAsset;
            IF @@ROWCOUNT <> 1
                THROW 51733, 'The approved sample asset was not deleted. The import was canceled.', 1;
        END;
        EXEC sys.sp_executesql @ImportWrite, N'@UseResidualVal char(1)', @ImportUseResidualVal;
    END;

    -- Read the saved master inputs. The trace calls the totals RPC before and
    -- after the calculation RPC, using the form's current asset parameters.
    INSERT #T680138After EXEC sys.sp_executesql @MasterRead, N'@EMCo tinyint', @EMCo;
    DECLARE @Equipment nvarchar(60), @Asset nvarchar(60);
    DECLARE @CalcPurchase money, @CalcResidual money, @CalcMonths int,
            @CalcStart smalldatetime, @CalcFYEM smalldatetime, @CalcDispose smalldatetime,
            @CalcMethod char(1), @CalcFactor decimal(19,8), @Recalculate char(1),
            @CalcTotal numeric(12,2), @Taken numeric(12,2), @Balance numeric(12,2),
            @NativeReturn int, @TotalsMessage varchar(60), @CalcError varchar(8000), @NativeFailure nvarchar(2048);
    DECLARE calculate_assets CURSOR LOCAL FAST_FORWARD FOR
        SELECT w.Equipment, w.Asset, a.PurchasePrice, a.ResidualValue, a.LifeMonths,
               a.FirstMonth, a.DisposedMonth, a.DeprMethod, a.DeclineFactor, a.TotalDepr
        FROM #T680138Work AS w
        LEFT JOIN #T680138After AS a ON a.EMCo = w.EMCo AND a.Equipment = w.Equipment AND a.Asset = w.Asset
        ORDER BY w.Equipment, w.Asset;
    OPEN calculate_assets;
    FETCH NEXT FROM calculate_assets INTO @Equipment, @Asset, @CalcPurchase, @CalcResidual,
        @CalcMonths, @CalcStart, @CalcDispose, @CalcMethod, @CalcFactor, @CalcTotal;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF @CalcPurchase IS NULL OR @CalcResidual IS NULL OR @CalcStart IS NULL OR @CalcTotal IS NULL
            OR @CalcMethod IS NULL OR @CalcMethod <> 'S' OR @CalcDispose IS NOT NULL OR @CalcStart <> @ImportMonth
            THROW 51721, 'The saved asset is missing valid inputs for the native Calculate call.', 1;

        SELECT @CalcFYEM = @StraightLineFYEM, @CalcFactor = 1, @Recalculate = @NewAssetRecalculate;
        SELECT @Taken = 0, @Balance = @CalcTotal, @TotalsMessage = NULL, @CalcError = '';

        EXEC @NativeReturn = dbo.vspEMAssetTotals
             @emco = @EMCo, @equipment = @Equipment, @asset = @Asset, @TotalDeprAmt = @CalcTotal,
             @taken = @Taken OUTPUT, @balance = @Balance OUTPUT,
             @recalc = @Recalculate OUTPUT, @msg = @TotalsMessage OUTPUT;
        IF XACT_STATE() <> 1 OR @@TRANCOUNT <> 1
            THROW 51701, 'The traced totals call did not preserve the outer transaction.', 1;
        IF @NativeReturn <> 0 OR NULLIF(LTRIM(RTRIM(@TotalsMessage)), '') IS NOT NULL
            OR @Recalculate IS NULL OR @Recalculate NOT IN ('Y','N')
        BEGIN
            SET @NativeFailure = CONCAT(N'vspEMAssetTotals before Calculate returned ', @NativeReturn,
                N' (recalc=', COALESCE(@Recalculate, '?'), N'). ', @TotalsMessage);
            THROW 51722, @NativeFailure, 1;
        END;

        EXEC @NativeReturn = dbo.vspEMDepreciationMain
             @EMCo = @EMCo, @Equipment = @Equipment, @Asset = @Asset,
             @PurchasePrice = @CalcPurchase, @SalvageVal = @CalcResidual, @NumMonths = @CalcMonths,
             @StartDate = @CalcStart, @FYEM = @CalcFYEM, @ReCalculate = @Recalculate,
             @Method = @CalcMethod, @DeclineFactor = @CalcFactor,
             @DisposeDate = @CalcDispose, @errmsg = @CalcError OUTPUT;
        IF XACT_STATE() <> 1 OR @@TRANCOUNT <> 1
            THROW 51701, 'The traced Calculate call did not preserve the outer transaction.', 1;
        IF @NativeReturn <> 0 OR NULLIF(LTRIM(RTRIM(@CalcError)), '') IS NOT NULL
        BEGIN
            SET @NativeFailure = LEFT(CONCAT(N'vspEMDepreciationMain returned ', @NativeReturn, N'. ', @CalcError), 2048);
            THROW 51723, @NativeFailure, 1;
        END;

        SET @TotalsMessage = NULL;
        EXEC @NativeReturn = dbo.vspEMAssetTotals
             @emco = @EMCo, @equipment = @Equipment, @asset = @Asset, @TotalDeprAmt = @CalcTotal,
             @taken = @Taken OUTPUT, @balance = @Balance OUTPUT,
             @recalc = @Recalculate OUTPUT, @msg = @TotalsMessage OUTPUT;
        IF XACT_STATE() <> 1 OR @@TRANCOUNT <> 1
            THROW 51701, 'The traced totals call did not preserve the outer transaction.', 1;
        IF @NativeReturn <> 0 OR NULLIF(LTRIM(RTRIM(@TotalsMessage)), '') IS NOT NULL
        BEGIN
            SET @NativeFailure = CONCAT(N'vspEMAssetTotals after Calculate returned ', @NativeReturn, N'. ', @TotalsMessage);
            THROW 51724, @NativeFailure, 1;
        END;

        FETCH NEXT FROM calculate_assets INTO @Equipment, @Asset, @CalcPurchase, @CalcResidual,
            @CalcMonths, @CalcStart, @CalcDispose, @CalcMethod, @CalcFactor, @CalcTotal;
    END;
    CLOSE calculate_assets;
    DEALLOCATE calculate_assets;

    TRUNCATE TABLE #T680138After;
    INSERT #T680138After EXEC sys.sp_executesql @MasterRead, N'@EMCo tinyint', @EMCo;
    INSERT #T680138ScheduleAfter EXEC sys.sp_executesql @ScheduleRead, N'@EMCo tinyint', @EMCo;

    BEGIN
        IF EXISTS
        (
            SELECT EMCo,Equipment,Asset,Description,PurchasePrice,ResidualValue,DeprMethod,FirstMonth,
                   LifeMonths,AccumulatedAccount,ExpenseAccount,AssetAccount,DisposedMonth,TotalDepr,GLCo
            FROM #T680138Import
            EXCEPT
            SELECT EMCo,Equipment,Asset,Description,PurchasePrice,ResidualValue,DeprMethod,FirstMonth,
                   LifeMonths,AccumulatedAccount,ExpenseAccount,AssetAccount,DisposedMonth,TotalDepr,GLCo
            FROM #T680138After
        ) THROW 51705, 'One or more imported asset settings do not match the staged data.', 1;

        IF EXISTS
        (
            SELECT 1 FROM #T680138Import AS i
            OUTER APPLY
            (
                SELECT MIN(s.DeprMonth) AS FirstScheduledMonth, SUM(COALESCE(s.AmountToTake,0)) AS ScheduledAmount
                FROM #T680138ScheduleAfter AS s
                WHERE s.EMCo = i.EMCo AND s.Equipment = i.Equipment AND s.Asset = i.Asset
            ) AS sch
            WHERE sch.FirstScheduledMonth < i.FirstMonth
               OR (i.PurchasePrice > 0 AND (sch.FirstScheduledMonth IS NULL OR sch.FirstScheduledMonth <> i.FirstMonth))
               OR ABS(COALESCE(sch.ScheduledAmount,0) - (i.PurchasePrice - i.ResidualValue)) >= 0.005
        ) THROW 51706, 'An incoming asset failed schedule start-month or amount verification.', 1;
        IF EXISTS
        (
            SELECT 1 FROM #T680138ScheduleAfter AS s
            JOIN #T680138Work AS w ON w.EMCo = s.EMCo AND w.Equipment = s.Equipment AND w.Asset = s.Asset
            WHERE COALESCE(s.AmountTaken,0) <> 0
        ) THROW 51707, 'A newly inserted asset unexpectedly has depreciation taken.', 1;
    END;

    -- Result set for Kim. ROLLBACK results show the trial state before rollback.
    SELECT a.EMCo, a.Equipment, a.Asset, a.PurchasePrice, a.ResidualValue,
           a.FirstMonth, a.DisposedMonth,
           MIN(s.DeprMonth) AS FirstScheduledMonth, MAX(s.DeprMonth) AS LastScheduledMonth,
           SUM(s.AmountToTake) AS ScheduledAmount, SUM(s.AmountTaken) AS AmountTaken
    FROM #T680138After AS a
    JOIN #T680138ScheduleKeys AS k ON k.EMCo = a.EMCo AND k.Equipment = a.Equipment AND k.Asset = a.Asset
    LEFT JOIN #T680138ScheduleAfter AS s ON s.EMCo = a.EMCo AND s.Equipment = a.Equipment AND s.Asset = a.Asset
    WHERE EXISTS (SELECT 1 FROM #T680138Import AS i WHERE i.EMCo = a.EMCo
                  AND i.Equipment = a.Equipment AND i.Asset = a.Asset)
    GROUP BY a.EMCo,a.Equipment,a.Asset,a.PurchasePrice,a.ResidualValue,a.FirstMonth,a.DisposedMonth
    ORDER BY a.Equipment, a.Asset;

    IF @BackupRunId IS NOT NULL
    BEGIN
        SET @BackupSql = N'
            SELECT a.* INTO ' + @AssetAfter + N' FROM ' + @MasterName + N' AS a
            JOIN #T680138Work AS k ON ' + @MasterWorkJoin + N';
            SELECT s.* INTO ' + @ScheduleAfter + N' FROM ' + @ScheduleName + N' AS s
            JOIN #T680138Work AS k ON k.EMCo = s.EMCo AND k.Equipment = s.Equipment AND k.Asset = s.Asset;
            UPDATE ' + @BackupRunTable + N' SET CompletedUtc = SYSUTCDATETIME();';
        EXEC sys.sp_executesql @BackupSql;
    END;

    IF @Action = 'COMMIT' COMMIT TRANSACTION;
    ELSE ROLLBACK TRANSACTION;

    SELECT N'IMPORT' AS Phase, @Action AS Result, @WorkCount AS AssetsCalculated,
           CONVERT(int, @ReplaceSample) AS SampleReplacementCount,
           CONVERT(varchar(66), @WorkKeyHash, 1) AS WorkKeyHash,
           CASE WHEN @Action = 'COMMIT' THEN @BackupRunId END AS BackupRunId,
           CASE WHEN @Action = 'COMMIT' AND @BackupRunId IS NOT NULL THEN @BackupSchema END AS BackupSchema,
           CASE WHEN @Action = 'COMMIT' THEN @BackupPrefix END AS BackupTablePrefix;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    SELECT N'IMPORT' AS FailedPhase, @Equipment AS LastEquipment, @Asset AS LastAsset,
           @BackupRunId AS AttemptedBackupRunId,
           ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
    THROW;
END CATCH;
