/*
Ticket #680138 | ENTACT | Vista EM Asset Setup | EM company 1 | Phase 1 - October disposal

Run this entire batch in SSMS with the Vista test database selected first.
Preview is the default. It shows the planned work and Vista metadata without
changing Vista records. Before running ROLLBACK or COMMIT, copy the server,
database, work count, and work key hash from the reviewed phase preview.
Load dbo.BIG_EM_Assets_Import with 00-680138-entact-load-workbook.sql first.

Set Month Disposed Of to October 2026 where blank on existing assets. Run
Calculate for assets with an existing depreciation schedule. Assets without a
schedule still receive the disposal month. Preview shows both groups.
The embedded workbook keys protect incoming assets from disposal.
Run after hours in production after a successful ROLLBACK test. Give Kim the
results to compare to the pilot asset (equipment 1477, asset 900108), existing
balances, and the October GL baseline before running the import file.

ROLLBACK executes the configured operations within a transaction, verifies
the results, and rolls back. COMMIT performs the same checks before commit.
Before changing Vista records, this batch copies the EM company 1 rows in the
asset master and depreciation schedule to transaction-protected backup tables.
Save the BackupRunId returned by COMMIT. The recovery script uses that ID and
the saved work keys to reverse that run. ROLLBACK exercises the same copies and
reverts them with its trial changes. Vista audit history is retained.
Recover any committed November import before recovering the October disposal.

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

DECLARE @EMCo tinyint = 1;
DECLARE @DisposalMonth date = '20261001';
DECLARE @ImportMonth date = '20261101';
DECLARE @FiscalYearEnd date = NULL; -- Required if a legacy asset uses declining balance
DECLARE @StraightLineFYEM smalldatetime = '20001201'; -- Captured straight-line form value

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
IF @FiscalYearEnd IS NOT NULL AND (DAY(@FiscalYearEnd) <> 1 OR TRY_CONVERT(smalldatetime, @FiscalYearEnd) IS NULL)
    THROW 51711, 'Fiscal year end must use the first day of the Vista fiscal year-end month.', 1;

DROP TABLE IF EXISTS #T680138Source, #T680138Equipment, #T680138Master,
    #T680138After, #T680138Work, #T680138ScheduleBefore,
    #T680138ScheduleAfter, #T680138ScheduleKeys;
DROP TABLE IF EXISTS #T680138DisposePlan;

CREATE TABLE #T680138Source
(
    WorkbookRow int NOT NULL UNIQUE,
    EMCo tinyint NOT NULL,
    Equipment nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    Asset nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    PRIMARY KEY (EMCo, Equipment, Asset)
);

-- Take a consistent staging snapshot. All further validation and DML use this copy.
INSERT #T680138Source (WorkbookRow, EMCo, Equipment, Asset)
EXEC sys.sp_executesql N'
    SELECT WorkbookRow, EMCo, Equipment, Asset
    FROM dbo.BIG_EM_Assets_Import WITH (HOLDLOCK);';

IF (SELECT COUNT(*) FROM #T680138Source) <> 2169
    OR EXISTS (SELECT 1 FROM #T680138Source WHERE EMCo <> @EMCo)
    THROW 51685, 'The incoming asset keys do not match the reviewed workbook count and company.', 1;

SELECT @@SERVERNAME AS CurrentServer, DB_NAME() AS CurrentDatabase, @EMCo AS EMCo, 'DISPOSE' AS Phase, @Action AS Action,
       @DisposalMonth AS DisposalMonth, N'dbo.BIG_EM_Assets_Import' AS WorkbookStagingTable,
       (SELECT COUNT(*) FROM #T680138Source) AS IncomingWorkbookKeys;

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
END;

IF COL_LENGTH(N'dbo.bEMEM', N'EMCo') IS NULL OR COL_LENGTH(N'dbo.bEMEM', N'Equipment') IS NULL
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
DECLARE @MasterRead nvarchar(max) = N'SELECT ' + @ColumnList + N',{DeclineFactor},{TotalDepr},{GLCo} FROM ' + @MasterName
    + CASE WHEN @Action = 'PREVIEW' THEN N'' ELSE N' WITH (UPDLOCK,HOLDLOCK)' END
    + N' WHERE {EMCo} = @EMCo;';
DECLARE @DisposeWrite nvarchar(max) = N'UPDATE a SET {DisposedMonth} = @DisposalMonth FROM '
    + @MasterName + N' AS a JOIN #T680138Work AS w ON a.{EMCo} = w.EMCo'
    + N' AND a.{Equipment} = w.Equipment AND a.{Asset} = w.Asset WHERE a.{DisposedMonth} IS NULL;';
DECLARE @FieldName sysname, @ColumnName sysname, @Token nvarchar(130);
DECLARE map_fields CURSOR LOCAL FAST_FORWARD FOR SELECT FieldName, ColumnName FROM @AssetMap;
OPEN map_fields;
FETCH NEXT FROM map_fields INTO @FieldName, @ColumnName;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @Token = N'{' + @FieldName + N'}';
    SET @MasterRead = REPLACE(@MasterRead, @Token, QUOTENAME(@ColumnName));
    SET @DisposeWrite = REPLACE(@DisposeWrite, @Token, QUOTENAME(@ColumnName));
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

    INSERT #T680138Work (EMCo, Equipment, Asset)
    SELECT a.EMCo, a.Equipment, a.Asset
    FROM #T680138Master AS a
    WHERE a.DisposedMonth IS NULL
      AND NOT EXISTS (SELECT 1 FROM #T680138Source AS s WHERE s.EMCo = a.EMCo
                      AND s.Equipment = a.Equipment AND s.Asset = a.Asset);
    INSERT #T680138ScheduleKeys (EMCo, Equipment, Asset)
    SELECT EMCo, Equipment, Asset FROM #T680138Work
    UNION
    SELECT a.EMCo, a.Equipment, a.Asset
    FROM #T680138Master AS a
    WHERE a.DisposedMonth = @DisposalMonth
      AND NOT EXISTS (SELECT 1 FROM #T680138Source AS s WHERE s.EMCo = a.EMCo
                        AND s.Equipment = a.Equipment AND s.Asset = a.Asset)
    ;

    INSERT #T680138ScheduleBefore EXEC sys.sp_executesql @ScheduleRead, N'@EMCo tinyint', @EMCo;


    DECLARE @WorkCount int = (SELECT COUNT(*) FROM #T680138Work);
    -- Ordered JSON preserves key boundaries, spelling, and padding when hashing.
    DECLARE @WorkKeyJson nvarchar(max) =
    (
        SELECT EMCo, Equipment, Asset
        FROM #T680138Work
        ORDER BY EMCo, Equipment COLLATE Latin1_General_100_BIN2, Asset COLLATE Latin1_General_100_BIN2
        FOR JSON PATH
    );
    -- Bind approval to the staging values this phase actually uses as well as the work keys.
    DECLARE @SourceJson nvarchar(max) =
    (
        SELECT WorkbookRow, EMCo, Equipment, Asset
        FROM #T680138Source
        ORDER BY WorkbookRow
        FOR JSON PATH
    );
    DECLARE @WorkKeyHash varbinary(32) = HASHBYTES('SHA2_256',
        CONCAT(N'[', COALESCE(@WorkKeyJson, N'[]'), N',', COALESCE(@SourceJson, N'[]'), N']'));
    -- Classify from the schedule snapshot before changing any disposal dates.
    SELECT w.EMCo, w.Equipment, w.Asset, MAX(s.DeprMonth) AS LastScheduleMonth
    INTO #T680138DisposePlan
    FROM #T680138Work AS w
    LEFT JOIN #T680138ScheduleBefore AS s
        ON s.EMCo = w.EMCo AND s.Equipment = w.Equipment AND s.Asset = w.Asset
    GROUP BY w.EMCo, w.Equipment, w.Asset;

    DECLARE @CalculateWorkCount int = (SELECT COUNT(LastScheduleMonth) FROM #T680138DisposePlan);
    SELECT 'DISPOSE' AS Phase, @WorkCount AS WorkCount, CONVERT(varchar(66), @WorkKeyHash, 1) AS WorkKeyHash,
           @CalculateWorkCount AS CalculateCount,
           @WorkCount - @CalculateWorkCount AS SkipNoScheduleCount;

    SELECT a.*, p.LastScheduleMonth,
           CASE WHEN p.LastScheduleMonth IS NULL THEN 'SKIP_NO_SCHEDULE' ELSE 'CALCULATE' END AS CalculateAction
    FROM #T680138Master AS a
    JOIN #T680138DisposePlan AS p ON p.EMCo = a.EMCo AND p.Equipment = a.Equipment AND p.Asset = a.Asset
    ORDER BY a.Equipment, a.Asset;

    SELECT s.WorkbookRow, a.Equipment, a.Asset, a.FirstMonth AS ExistingFirstMonth,
           a.DisposedMonth AS ExistingDisposedMonth
    FROM #T680138Source AS s
    JOIN #T680138Master AS a ON a.EMCo = s.EMCo AND a.Equipment = s.Equipment AND a.Asset = s.Asset
    ORDER BY s.WorkbookRow;

    IF @Action = 'PREVIEW' RETURN;
    IF @WorkCount <> @ExpectedWorkCount
        THROW 51694, 'The actual work count differs from preview. Review the current candidate list.', 1;
    IF @WorkKeyHash IS NULL OR @WorkKeyHash <> @ExpectedWorkKeyHash
        THROW 51730, 'The asset keys or staged values differ from the approved preview. Review a fresh preview.', 1;

    BEGIN
        IF EXISTS (SELECT 1 FROM #T680138Master AS a JOIN #T680138Source AS s
                   ON s.EMCo = a.EMCo AND s.Equipment = a.Equipment AND s.Asset = a.Asset
                   WHERE a.DisposedMonth IS NULL AND (a.FirstMonth IS NULL OR a.FirstMonth <> @ImportMonth))
            THROW 51708, 'An existing blank-disposal asset uses an incoming key. Resolve the overlap before disposal.', 1;
        IF EXISTS (SELECT 1 FROM #T680138Master AS a JOIN #T680138Work AS w
                   ON w.EMCo = a.EMCo AND w.Equipment = a.Equipment AND w.Asset = a.Asset
                   WHERE a.FirstMonth > @DisposalMonth)
            THROW 51695, 'A disposal candidate starts after October. Review the candidate dates in preview.', 1;
        IF EXISTS (SELECT 1 FROM #T680138ScheduleBefore
                   WHERE DeprMonth > @DisposalMonth AND COALESCE(AmountTaken,0) <> 0)
            THROW 51696, 'A legacy schedule shows depreciation already taken after October. Review with accounting.', 1;
        IF EXISTS (SELECT 1 FROM #T680138Master AS a JOIN #T680138DisposePlan AS p
                   ON p.EMCo = a.EMCo AND p.Equipment = a.Equipment AND p.Asset = a.Asset
                   WHERE p.LastScheduleMonth IS NOT NULL AND a.DeprMethod = 'D'
                     AND (@FiscalYearEnd IS NULL OR COALESCE(a.DeclineFactor, 0) <= 0))
            THROW 51719, 'A declining-balance asset requires the correct fiscal year-end month and a valid factor.', 1;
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
        EXEC sys.sp_executesql @BackupSql, @BackupParams, @BackupRunId, N'DISPOSE',
             @EMCo, @DisposalMonth, @WorkCount, @ReplaceSample, @AssetSchema, @AssetObject, @ScheduleSchema,
             @ScheduleObject, @MasterEMCoColumn, @MasterEquipmentColumn, @MasterAssetColumn, @MasterDisposalColumn;

        EXEC sys.sp_executesql @DisposeWrite, N'@DisposalMonth date', @DisposalMonth;
    END;

    -- Read the saved master inputs. The trace calls the totals RPC before and
    -- after the calculation RPC, using the form's current asset parameters.
    INSERT #T680138After EXEC sys.sp_executesql @MasterRead, N'@EMCo tinyint', @EMCo;
    DECLARE @Equipment nvarchar(60), @Asset nvarchar(60);
    DECLARE @CalcPurchase money, @CalcResidual money, @CalcMonths int,
            @CalcStart smalldatetime, @CalcFYEM smalldatetime, @CalcDispose smalldatetime,
            @CalcMethod char(1), @CalcFactor decimal(19,8), @Recalculate char(1),
            @CalcTotal numeric(12,2), @Taken numeric(12,2), @Balance numeric(12,2),
            @TakenBefore numeric(12,2), @BalanceBefore numeric(12,2),
            @NativeReturn int, @TotalsMessage varchar(60), @CalcError varchar(8000), @NativeFailure nvarchar(2048);
    DECLARE calculate_assets CURSOR LOCAL FAST_FORWARD FOR
        SELECT w.Equipment, w.Asset, a.PurchasePrice, a.ResidualValue, a.LifeMonths,
               a.FirstMonth, a.DisposedMonth, a.DeprMethod, a.DeclineFactor, a.TotalDepr
        FROM #T680138Work AS w
        JOIN #T680138DisposePlan AS p ON p.EMCo = w.EMCo AND p.Equipment = w.Equipment AND p.Asset = w.Asset
                                      AND p.LastScheduleMonth IS NOT NULL
        LEFT JOIN #T680138After AS a ON a.EMCo = w.EMCo AND a.Equipment = w.Equipment AND a.Asset = w.Asset
        ORDER BY w.Equipment, w.Asset;
    OPEN calculate_assets;
    FETCH NEXT FROM calculate_assets INTO @Equipment, @Asset, @CalcPurchase, @CalcResidual,
        @CalcMonths, @CalcStart, @CalcDispose, @CalcMethod, @CalcFactor, @CalcTotal;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF @CalcPurchase IS NULL OR @CalcResidual IS NULL OR @CalcStart IS NULL OR @CalcTotal IS NULL
            OR @CalcMethod IS NULL OR @CalcMethod NOT IN ('S','D')
            OR @CalcDispose IS NULL OR @CalcDispose <> @DisposalMonth OR COALESCE(@CalcMonths,0) <= 0
            THROW 51721, 'The saved asset is missing valid inputs for the native Calculate call.', 1;

        SET @CalcFYEM = CASE WHEN @CalcMethod = 'D' THEN @FiscalYearEnd ELSE @StraightLineFYEM END;
        SET @CalcFactor = CASE WHEN @CalcMethod = 'S' THEN 1 ELSE @CalcFactor END;
        SET @Recalculate = 'Y';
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
        SELECT @TakenBefore = @Taken, @BalanceBefore = @Balance;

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
        IF EXISTS (SELECT @TakenBefore, @BalanceBefore EXCEPT SELECT @Taken, @Balance)
            THROW 51725, 'The native Calculate call changed the original taken amount or asset balance.', 1;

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
            SELECT 1 FROM #T680138Work AS w
            JOIN #T680138Master AS b ON b.EMCo = w.EMCo AND b.Equipment = w.Equipment AND b.Asset = w.Asset
            LEFT JOIN #T680138After AS a ON a.EMCo = w.EMCo AND a.Equipment = w.Equipment AND a.Asset = w.Asset
            WHERE a.EMCo IS NULL OR a.DisposedMonth IS NULL OR a.DisposedMonth <> @DisposalMonth
                  OR EXISTS (SELECT b.PurchasePrice,b.ResidualValue,b.TotalDepr
                             EXCEPT SELECT a.PurchasePrice,a.ResidualValue,a.TotalDepr)
        ) THROW 51702, 'Disposal settings or original asset values did not pass verification.', 1;

        IF EXISTS (SELECT 1 FROM #T680138ScheduleAfter WHERE DeprMonth > @DisposalMonth)
            THROW 51703, 'An October disposal still has schedule rows after October.', 1;
        IF EXISTS
        (
            SELECT EMCo,Equipment,Asset,DeprMonth,AmountToTake,AmountTaken
            FROM #T680138ScheduleBefore WHERE DeprMonth <= @DisposalMonth
            EXCEPT
            SELECT EMCo,Equipment,Asset,DeprMonth,AmountToTake,AmountTaken
            FROM #T680138ScheduleAfter WHERE DeprMonth <= @DisposalMonth
        ) OR EXISTS
        (
            SELECT EMCo,Equipment,Asset,DeprMonth,AmountToTake,AmountTaken
            FROM #T680138ScheduleAfter WHERE DeprMonth <= @DisposalMonth
            EXCEPT
            SELECT EMCo,Equipment,Asset,DeprMonth,AmountToTake,AmountTaken
            FROM #T680138ScheduleBefore WHERE DeprMonth <= @DisposalMonth
        ) THROW 51704, 'A disposal changed depreciation history through October. Review the native call.', 1;
    END;

    -- Result set for Kim. ROLLBACK results show the trial state before rollback.
    SELECT a.EMCo, a.Equipment, a.Asset, a.PurchasePrice, a.ResidualValue,
           a.FirstMonth, a.DisposedMonth,
           MIN(s.DeprMonth) AS FirstScheduledMonth, MAX(s.DeprMonth) AS LastScheduledMonth,
           SUM(s.AmountToTake) AS ScheduledAmount, SUM(s.AmountTaken) AS AmountTaken
    FROM #T680138After AS a
    JOIN #T680138ScheduleKeys AS k ON k.EMCo = a.EMCo AND k.Equipment = a.Equipment AND k.Asset = a.Asset
    LEFT JOIN #T680138ScheduleAfter AS s ON s.EMCo = a.EMCo AND s.Equipment = a.Equipment AND s.Asset = a.Asset
    WHERE a.DisposedMonth = @DisposalMonth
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

    SELECT N'DISPOSE' AS Phase, @Action AS Result, @WorkCount AS AssetsDisposed,
           @CalculateWorkCount AS AssetsCalculated, @WorkCount - @CalculateWorkCount AS AssetsSkippedNoSchedule,
           CONVERT(varchar(66), @WorkKeyHash, 1) AS WorkKeyHash,
           CASE WHEN @Action = 'COMMIT' THEN @BackupRunId END AS BackupRunId,
           CASE WHEN @Action = 'COMMIT' AND @BackupRunId IS NOT NULL THEN @BackupSchema END AS BackupSchema,
           CASE WHEN @Action = 'COMMIT' THEN @BackupPrefix END AS BackupTablePrefix;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    SELECT N'DISPOSE' AS FailedPhase, @Equipment AS LastEquipment, @Asset AS LastAsset,
           @BackupRunId AS AttemptedBackupRunId,
           ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
    THROW;
END CATCH;
