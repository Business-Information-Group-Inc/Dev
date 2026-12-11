/*
Ticket #680138 | ENTACT | Recover a committed fixed asset phase

Set @BackupRunId and @BackupSchema from the committed phase result. Run this
batch in PREVIEW first. Use ROLLBACK to test the recovery in the Vista test
database. Use COMMIT only after reviewing the planned recovery. Set the exact
target SQL instance and database name for either write mode.

If both phases were committed, recover IMPORT before DISPOSE. Use this script
before depreciation posting for the affected assets. Preserve Vista audit
history. This recovery is limited to the asset master and depreciation schedule.
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @Action varchar(8) = 'PREVIEW';  -- PREVIEW, ROLLBACK or COMMIT
DECLARE @ExpectedServer sysname = NULL;  -- Exact @@SERVERNAME for ROLLBACK/COMMIT
DECLARE @ExpectedDatabase sysname = NULL;
DECLARE @BackupSchema sysname = N'dbo';
DECLARE @BackupRunId uniqueidentifier = NULL;

IF @@TRANCOUNT <> 0 OR (@@OPTIONS & 2) = 2
    THROW 51800, 'Start recovery outside a transaction with IMPLICIT_TRANSACTIONS OFF.', 1;
IF @Action IS NULL OR @Action NOT IN ('PREVIEW', 'ROLLBACK', 'COMMIT')
    THROW 51801, 'Set @Action to PREVIEW, ROLLBACK or COMMIT.', 1;
IF @BackupRunId IS NULL OR SCHEMA_ID(@BackupSchema) IS NULL
    THROW 51802, 'Set @BackupRunId and @BackupSchema from the committed phase result.', 1;
IF @Action <> 'PREVIEW'
BEGIN
    IF @@SERVERNAME IS NULL OR @ExpectedServer IS NULL OR @ExpectedServer <> @@SERVERNAME
        THROW 51819, 'Set @ExpectedServer to the exact Vista SQL instance from the recovery preview.', 1;
    IF @ExpectedDatabase IS NULL OR @ExpectedDatabase <> DB_NAME()
        THROW 51803, 'Set @ExpectedDatabase to the connected Vista database name.', 1;
END;

DECLARE @Prefix sysname = N'zzT680138_' + REPLACE(CONVERT(nvarchar(36), @BackupRunId), N'-', N'');
DECLARE @Owner nvarchar(130) = QUOTENAME(@BackupSchema) + N'.';
DECLARE @Run nvarchar(300) = @Owner + QUOTENAME(@Prefix + N'_Run'),
        @Keys nvarchar(300) = @Owner + QUOTENAME(@Prefix + N'_Keys'),
        @AssetBefore nvarchar(300) = @Owner + QUOTENAME(@Prefix + N'_EMDP_Before'),
        @AssetAfter nvarchar(300) = @Owner + QUOTENAME(@Prefix + N'_EMDP_After'),
        @ScheduleBefore nvarchar(300) = @Owner + QUOTENAME(@Prefix + N'_EMDS_Before'),
        @ScheduleAfter nvarchar(300) = @Owner + QUOTENAME(@Prefix + N'_EMDS_After');

IF OBJECT_ID(@Run, N'U') IS NULL OR OBJECT_ID(@Keys, N'U') IS NULL
    OR OBJECT_ID(@AssetBefore, N'U') IS NULL OR OBJECT_ID(@AssetAfter, N'U') IS NULL
    OR OBJECT_ID(@ScheduleBefore, N'U') IS NULL OR OBJECT_ID(@ScheduleAfter, N'U') IS NULL
    THROW 51804, 'The committed backup set is incomplete or unavailable in this database.', 1;

DROP TABLE IF EXISTS #T680138RecoverKeys;
CREATE TABLE #T680138RecoverKeys
(
    EMCo tinyint NOT NULL,
    Equipment nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    Asset nvarchar(60) COLLATE DATABASE_DEFAULT NOT NULL,
    PRIMARY KEY (EMCo, Equipment, Asset)
);

DECLARE @Phase varchar(7), @SourceDatabase sysname, @EMCo tinyint, @DisposalMonth date,
        @WorkCount int, @CompletedUtc datetime2(7), @RecoveredUtc datetime2(7),
        @AssetSchema sysname, @AssetObject sysname, @ScheduleSchema sysname, @ScheduleObject sysname,
        @MasterEMCoColumn sysname, @MasterEquipmentColumn sysname,
        @MasterAssetColumn sysname, @MasterDisposalColumn sysname;
DECLARE @ReplaceSample bit = 0;
BEGIN TRY
    IF @Action <> 'PREVIEW'
    BEGIN
        BEGIN TRANSACTION;
        DECLARE @LockResult int;
        EXEC @LockResult = sys.sp_getapplock @Resource = N'ENTACT:EM-Asset-Setup:680138:1',
             @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0 THROW 51805, 'Could not obtain the ticket run lock.', 1;
    END;

    DECLARE @ReadHint nvarchar(30) = CASE WHEN @Action = 'PREVIEW' THEN N'' ELSE N' WITH (UPDLOCK,HOLDLOCK)' END;
    DECLARE @Sql nvarchar(max) = N'
        SELECT @Phase = Phase, @SourceDatabase = SourceDatabase, @EMCo = EMCo,
               @DisposalMonth = DisposalMonth, @WorkCount = WorkCount,
               @CompletedUtc = CompletedUtc, @RecoveredUtc = RecoveredUtc,
               @AssetSchema = AssetSchema, @AssetObject = AssetObject,
               @ScheduleSchema = ScheduleSchema, @ScheduleObject = ScheduleObject,
               @MasterEMCoColumn = MasterEMCoColumn, @MasterEquipmentColumn = MasterEquipmentColumn,
               @MasterAssetColumn = MasterAssetColumn, @MasterDisposalColumn = MasterDisposalColumn'
        + CASE WHEN COL_LENGTH(@Run, N'ReplaceSample') IS NOT NULL THEN N', @ReplaceSample = ReplaceSample' ELSE N'' END
        + N' FROM ' + @Run + @ReadHint + N' WHERE RunId = @RunId;';
    EXEC sys.sp_executesql @Sql,
        N'@RunId uniqueidentifier,@Phase varchar(7) OUTPUT,@SourceDatabase sysname OUTPUT,@EMCo tinyint OUTPUT,
          @DisposalMonth date OUTPUT,@WorkCount int OUTPUT,@CompletedUtc datetime2(7) OUTPUT,@RecoveredUtc datetime2(7) OUTPUT,
          @AssetSchema sysname OUTPUT,@AssetObject sysname OUTPUT,@ScheduleSchema sysname OUTPUT,@ScheduleObject sysname OUTPUT,
          @MasterEMCoColumn sysname OUTPUT,@MasterEquipmentColumn sysname OUTPUT,@MasterAssetColumn sysname OUTPUT,@MasterDisposalColumn sysname OUTPUT,
          @ReplaceSample bit OUTPUT',
        @BackupRunId, @Phase OUTPUT, @SourceDatabase OUTPUT, @EMCo OUTPUT, @DisposalMonth OUTPUT,
        @WorkCount OUTPUT, @CompletedUtc OUTPUT, @RecoveredUtc OUTPUT, @AssetSchema OUTPUT, @AssetObject OUTPUT,
        @ScheduleSchema OUTPUT, @ScheduleObject OUTPUT, @MasterEMCoColumn OUTPUT,
        @MasterEquipmentColumn OUTPUT, @MasterAssetColumn OUTPUT, @MasterDisposalColumn OUTPUT, @ReplaceSample OUTPUT;

    IF @CompletedUtc IS NULL OR ISNULL(@SourceDatabase, N'') <> DB_NAME() OR ISNULL(@EMCo, 0) <> 1
        OR @Phase IS NULL OR @Phase NOT IN ('DISPOSE', 'IMPORT') OR COALESCE(@WorkCount, 0) <= 0
        OR @DisposalMonth IS NULL OR @DisposalMonth <> '20261001'
        OR @ReplaceSample IS NULL OR (@ReplaceSample = 1 AND @Phase <> 'IMPORT')
        THROW 51806, 'The backup set does not identify a completed ENTACT phase in this database.', 1;
    IF @RecoveredUtc IS NOT NULL THROW 51807, 'This backup set has already been recovered.', 1;

    SET @Sql = N'INSERT #T680138RecoverKeys (EMCo,Equipment,Asset) SELECT EMCo,Equipment,Asset FROM ' + @Keys + N';';
    EXEC sys.sp_executesql @Sql;
    IF (SELECT COUNT(*) FROM #T680138RecoverKeys) <> @WorkCount
        OR EXISTS (SELECT 1 FROM #T680138RecoverKeys WHERE EMCo <> @EMCo)
        THROW 51808, 'The saved work keys do not match the backup set.', 1;

    DECLARE @Master nvarchar(517) = QUOTENAME(@AssetSchema) + N'.' + QUOTENAME(@AssetObject);
    DECLARE @Schedule nvarchar(517) = QUOTENAME(@ScheduleSchema) + N'.' + QUOTENAME(@ScheduleObject);
    DECLARE @MasterId int = OBJECT_ID(@Master, N'U'), @ScheduleId int = OBJECT_ID(@Schedule, N'U');
    IF @MasterId IS NULL OR @ScheduleId IS NULL OR COL_LENGTH(@Master, @MasterDisposalColumn) IS NULL
        THROW 51809, 'A Vista table or disposal column recorded in the backup is unavailable.', 1;

    DECLARE @MasterJoin nvarchar(750) = N'k.EMCo = v.' + QUOTENAME(@MasterEMCoColumn)
        + N' AND k.Equipment = v.' + QUOTENAME(@MasterEquipmentColumn)
        + N' AND k.Asset = v.' + QUOTENAME(@MasterAssetColumn);
    DECLARE @ScheduleJoin nvarchar(200) = N'k.EMCo = v.EMCo AND k.Equipment = v.Equipment AND k.Asset = v.Asset';
    DECLARE @Scope nvarchar(100) = N' AS v JOIN #T680138RecoverKeys AS k ON ';
    DECLARE @LockedScope nvarchar(140) = N' AS v' + @ReadHint + N' JOIN #T680138RecoverKeys AS k ON ';

    -- Compare actual saved rows, including original keys and all visible data.
    -- Text comparisons use binary representations to catch case and space changes.
    DECLARE @Targets table
    (
        TargetId int PRIMARY KEY,
        LiveName nvarchar(517),
        BeforeName nvarchar(300),
        AfterName nvarchar(300),
        KeyJoin nvarchar(750)
    );
    INSERT @Targets VALUES
        (@MasterId, @Master, @AssetBefore, @AssetAfter, @MasterJoin),
        (@ScheduleId, @Schedule, @ScheduleBefore, @ScheduleAfter, @ScheduleJoin);

    DECLARE @TargetId int, @LiveName nvarchar(517), @BeforeName nvarchar(300), @AfterName nvarchar(300),
            @KeyJoin nvarchar(750), @CompareColumns nvarchar(max), @RestoreColumns nvarchar(max),
            @MasterRestoreColumns nvarchar(max), @ScheduleRestoreColumns nvarchar(max),
            @LiveRows nvarchar(max), @AfterRows nvarchar(max), @ErrorText nvarchar(2048);
    DECLARE recovery_targets CURSOR LOCAL FAST_FORWARD FOR
        SELECT TargetId, LiveName, BeforeName, AfterName, KeyJoin FROM @Targets ORDER BY TargetId;
    OPEN recovery_targets;
    FETCH NEXT FROM recovery_targets INTO @TargetId, @LiveName, @BeforeName, @AfterName, @KeyJoin;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF EXISTS
        (
            SELECT 1 FROM sys.columns AS c
            WHERE c.object_id = @TargetId AND c.is_hidden = 0
              AND (c.system_type_id = 240
                OR COL_LENGTH(@BeforeName, c.name) IS NULL OR COL_LENGTH(@AfterName, c.name) IS NULL)
        ) OR EXISTS
        (
            SELECT name FROM sys.columns WHERE object_id IN (OBJECT_ID(@BeforeName), OBJECT_ID(@AfterName))
            EXCEPT SELECT name FROM sys.columns WHERE object_id = @TargetId AND is_hidden = 0
        ) THROW 51810, 'The saved and live table columns differ or include an unsupported CLR type. Review recovery manually.', 1;

        DECLARE @Columns table (ColumnId int PRIMARY KEY, TypeId tinyint, Projection nvarchar(600));
        DELETE FROM @Columns;
        INSERT @Columns (ColumnId, TypeId, Projection)
        SELECT column_id, system_type_id,
               CASE
                   WHEN system_type_id IN (35,99,241) THEN N'CONVERT(varbinary(max),CONVERT(nvarchar(max),v.' + QUOTENAME(name) + N'))'
                   WHEN system_type_id IN (34,167,175,189,231,239) THEN N'CONVERT(varbinary(max),v.' + QUOTENAME(name) + N')'
                   ELSE N'v.' + QUOTENAME(name)
               END
        FROM sys.columns WHERE object_id = @TargetId AND is_hidden = 0;

        SELECT @CompareColumns = STUFF((SELECT N',' + Projection FROM @Columns
            ORDER BY ColumnId FOR XML PATH(''), TYPE).value('.', 'nvarchar(max)'), 1, 1, N'');
        SELECT @RestoreColumns = STUFF((SELECT N',' + Projection FROM @Columns WHERE TypeId <> 189
            ORDER BY ColumnId FOR XML PATH(''), TYPE).value('.', 'nvarchar(max)'), 1, 1, N'');
        IF @TargetId = @ScheduleId SET @ScheduleRestoreColumns = @RestoreColumns;
        ELSE SET @MasterRestoreColumns = @RestoreColumns;

        SET @LiveRows = N'SELECT ' + @CompareColumns + N' FROM ' + @LiveName + @LockedScope + @KeyJoin;
        SET @AfterRows = N'SELECT ' + @CompareColumns + N' FROM ' + @AfterName + @Scope + @KeyJoin;
        -- A row goal can pick nested loops expecting an early mismatch. Matching
        -- snapshots require a full comparison in both directions.
        SET @Sql = N'DECLARE @Mismatch bit;
                     SELECT @Mismatch = CASE WHEN EXISTS (' + @LiveRows + N' EXCEPT ' + @AfterRows + N')
                        OR EXISTS (' + @AfterRows + N' EXCEPT ' + @LiveRows + N')
                        THEN 1 ELSE 0 END
                     OPTION (USE HINT (''DISABLE_OPTIMIZER_ROWGOAL''));
                     IF @Mismatch = 1 THROW 51811, @ErrorText, 1;';
        SET @ErrorText = N'Live records in ' + @LiveName + N' have changed since the saved phase. No recovery has been applied.';
        EXEC sys.sp_executesql @Sql, N'@ErrorText nvarchar(2048)', @ErrorText;

        FETCH NEXT FROM recovery_targets INTO @TargetId, @LiveName, @BeforeName, @AfterName, @KeyJoin;
    END;
    CLOSE recovery_targets;
    DEALLOCATE recovery_targets;

    DECLARE @OriginalAssetRows nvarchar(max) = N' FROM ' + @AssetBefore + @Scope + @MasterJoin;
    DECLARE @OriginalScheduleRows nvarchar(max) = N' FROM ' + @ScheduleBefore + @Scope + @ScheduleJoin;
    DECLARE @BeforeScheduleValues nvarchar(max) = N'SELECT ' + @ScheduleRestoreColumns + @OriginalScheduleRows;
    DECLARE @AfterScheduleValues nvarchar(max) = N'SELECT ' + @ScheduleRestoreColumns + N' FROM ' + @ScheduleAfter + @Scope + @ScheduleJoin;
    DECLARE @DisposalField nvarchar(258) = QUOTENAME(@MasterDisposalColumn);
    DECLARE @MissingSchedule nvarchar(max) = @OriginalScheduleRows + N'
        WHERE NOT EXISTS (SELECT 1 FROM ' + @Schedule + N' AS s
          WHERE s.EMCo = v.EMCo AND s.Equipment = v.Equipment AND s.Asset = v.Asset AND s.[Month] = v.[Month])';

    IF @Phase = 'DISPOSE'
    BEGIN
        SET @Sql = N'IF (SELECT COUNT(*)' + @OriginalAssetRows + N') <> @WorkCount
                     OR EXISTS (SELECT 1' + @OriginalAssetRows + N' WHERE v.' + @DisposalField + N' IS NOT NULL)
                        THROW 51812, ''The disposal backup does not contain the original blank disposal records.'', 1;
                     DECLARE @Mismatch bit;
                     SELECT @Mismatch = CASE WHEN EXISTS (' + @AfterScheduleValues + N' EXCEPT ' + @BeforeScheduleValues + N')
                        THEN 1 ELSE 0 END
                     OPTION (USE HINT (''DISABLE_OPTIMIZER_ROWGOAL''));
                     IF @Mismatch = 1
                        THROW 51813, ''The disposal changed retained schedule rows. Review recovery with the backup copies.'', 1;
                     SELECT COUNT_BIG(*) AS ScheduleRowsToRestore' + @MissingSchedule + N';';
        EXEC sys.sp_executesql @Sql, N'@WorkCount int', @WorkCount;
    END
    ELSE
    BEGIN
        SET @Sql = N'IF (SELECT COUNT(*)' + @OriginalAssetRows + N') <> CONVERT(int,@ReplaceSample)
                       OR EXISTS (SELECT 1' + @OriginalAssetRows + N' WHERE k.Equipment <> N''9999999999'' OR k.Asset <> N''500046'')
                       OR EXISTS (SELECT 1' + @OriginalScheduleRows + N'
                           WHERE @ReplaceSample = 0 OR k.Equipment <> N''9999999999'' OR k.Asset <> N''500046''
                              OR COALESCE(v.AmtTaken,0) <> 0)
                        THROW 51814, ''The import backup has unexpected original records for the affected keys.'', 1;
                     IF EXISTS (SELECT 1 FROM ' + @Schedule + @LockedScope + @ScheduleJoin + N' WHERE COALESCE(v.AmtTaken,0) <> 0)
                        THROW 51815, ''The import has depreciation taken. Review with accounting before recovery.'', 1;
                     SELECT COUNT_BIG(*) AS ScheduleRowsToRemove FROM ' + @ScheduleAfter + N';
                     SELECT COUNT_BIG(*) AS OriginalSampleScheduleRowsToRestore' + @OriginalScheduleRows + N';';
        EXEC sys.sp_executesql @Sql, N'@ReplaceSample bit', @ReplaceSample;
    END;

    SELECT @@SERVERNAME AS CurrentServer, DB_NAME() AS CurrentDatabase,
           @BackupRunId AS BackupRunId, @Phase AS Phase, @Action AS Action, @WorkCount AS AffectedAssets,
           CONVERT(int, @ReplaceSample) AS OriginalSampleAssetsToRestore,
           @Master AS AssetTable, @Schedule AS ScheduleTable;
    SELECT EMCo, Equipment, Asset FROM #T680138RecoverKeys ORDER BY Equipment, Asset;
    IF @Action = 'PREVIEW' RETURN;

    DECLARE @RestoreTargets table
    (
        StepNumber int PRIMARY KEY,
        TargetId int NOT NULL,
        TableName nvarchar(517) NOT NULL,
        OriginalRows nvarchar(max) NOT NULL
    );

    IF @Phase = 'DISPOSE'
    BEGIN
        -- Restore the original disposal month before reinserting missing months.
        DECLARE @OriginalMasterJoin nvarchar(750) = REPLACE(@MasterJoin, N'v.', N'b.');
        SET @Sql = N'UPDATE v SET ' + @DisposalField + N' = b.' + @DisposalField + N'
                     FROM ' + @Master + @Scope + @MasterJoin + N'
                     JOIN ' + @AssetBefore + N' AS b ON ' + @OriginalMasterJoin + N';
                     IF @@ROWCOUNT <> @WorkCount THROW 51816, ''The recovered disposal asset count is incorrect.'', 1;';
        EXEC sys.sp_executesql @Sql, N'@WorkCount int', @WorkCount;

        INSERT @RestoreTargets VALUES (1, @ScheduleId, @Schedule, @MissingSchedule);
    END
    ELSE
    BEGIN
        SET @Sql = N'DELETE v FROM ' + @Schedule + @Scope + @ScheduleJoin + N';
                     DELETE v FROM ' + @Master + @Scope + @MasterJoin + N';
                     IF @@ROWCOUNT <> @WorkCount
                        OR EXISTS (SELECT 1 FROM ' + @Master + @Scope + @MasterJoin + N')
                        OR EXISTS (SELECT 1 FROM ' + @Schedule + @Scope + @ScheduleJoin + N')
                         THROW 51818, ''Imported asset or schedule removal did not pass verification.'', 1;';
        EXEC sys.sp_executesql @Sql, N'@WorkCount int', @WorkCount;

        IF @ReplaceSample = 1
            INSERT @RestoreTargets VALUES
                (1, @MasterId, @Master, @OriginalAssetRows),
                (2, @ScheduleId, @Schedule, @OriginalScheduleRows);
    END;

    -- Restore a replaced master row before restoring its schedule and keep original identities.
    DECLARE @RestoreFrom nvarchar(max), @InsertColumns nvarchar(max), @InsertValues nvarchar(max);
    DECLARE restore_rows CURSOR LOCAL FAST_FORWARD FOR
        SELECT TargetId, TableName, OriginalRows FROM @RestoreTargets ORDER BY StepNumber;
    OPEN restore_rows;
    FETCH NEXT FROM restore_rows INTO @TargetId, @LiveName, @RestoreFrom;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @InsertColumns = STUFF((SELECT N',' + QUOTENAME(name) FROM sys.columns
            WHERE object_id = @TargetId AND is_computed = 0 AND is_hidden = 0
              AND system_type_id <> 189 AND generated_always_type = 0
            ORDER BY column_id FOR XML PATH(''), TYPE).value('.', 'nvarchar(max)'), 1, 1, N''),
               @InsertValues = STUFF((SELECT N',v.' + QUOTENAME(name) FROM sys.columns
            WHERE object_id = @TargetId AND is_computed = 0 AND is_hidden = 0
              AND system_type_id <> 189 AND generated_always_type = 0
            ORDER BY column_id FOR XML PATH(''), TYPE).value('.', 'nvarchar(max)'), 1, 1, N'');

        SET @Sql = N'INSERT ' + @LiveName + N' (' + @InsertColumns + N') SELECT ' + @InsertValues + @RestoreFrom + N';';
        IF EXISTS (SELECT 1 FROM sys.identity_columns WHERE object_id = @TargetId)
        BEGIN
            DECLARE @IdentityOff nvarchar(600) = N'SET IDENTITY_INSERT ' + @LiveName + N' OFF;';
            DECLARE @IdentityInsertSql nvarchar(max) = N'SET IDENTITY_INSERT ' + @LiveName + N' ON;
                BEGIN TRY
                    ' + @Sql + N'
                END TRY
                BEGIN CATCH
                    ' + @IdentityOff + N'
                    THROW;
                END CATCH;
                ' + @IdentityOff;
            EXEC sys.sp_executesql @IdentityInsertSql;
        END;
        ELSE EXEC sys.sp_executesql @Sql;
        FETCH NEXT FROM restore_rows INTO @TargetId, @LiveName, @RestoreFrom;
    END;
    CLOSE restore_rows;
    DEALLOCATE restore_rows;

    IF @Phase = 'DISPOSE'
    BEGIN
        SET @Sql = N'IF EXISTS (SELECT 1 FROM ' + @Master + @Scope + @MasterJoin + N' WHERE v.' + @DisposalField + N' IS NOT NULL)
                       OR (SELECT COUNT(*) FROM ' + @Master + @Scope + @MasterJoin + N') <> @WorkCount
                        THROW 51817, ''Recovered disposal dates did not match the backup.'', 1;';
        EXEC sys.sp_executesql @Sql, N'@WorkCount int', @WorkCount;
    END
    ELSE
    BEGIN
        DECLARE @BeforeMasterValues nvarchar(max) = N'SELECT ' + @MasterRestoreColumns + @OriginalAssetRows;
        DECLARE @RecoveredMasterValues nvarchar(max) = N'SELECT ' + @MasterRestoreColumns + N' FROM ' + @Master + @Scope + @MasterJoin;
        SET @Sql = N'DECLARE @Mismatch bit;
                     SELECT @Mismatch = CASE WHEN EXISTS (' + @RecoveredMasterValues + N' EXCEPT ' + @BeforeMasterValues + N')
                       OR EXISTS (' + @BeforeMasterValues + N' EXCEPT ' + @RecoveredMasterValues + N')
                       THEN 1 ELSE 0 END
                     OPTION (USE HINT (''DISABLE_OPTIMIZER_ROWGOAL''));
                     IF @Mismatch = 1
                        THROW 51820, ''The recovered asset records did not match the backup.'', 1;';
        EXEC sys.sp_executesql @Sql;
    END;

    DECLARE @RecoveredScheduleValues nvarchar(max) = N'SELECT ' + @ScheduleRestoreColumns + N' FROM ' + @Schedule + @Scope + @ScheduleJoin;
    SET @Sql = N'DECLARE @Mismatch bit;
                 SELECT @Mismatch = CASE WHEN EXISTS (' + @RecoveredScheduleValues + N' EXCEPT ' + @BeforeScheduleValues + N')
                   OR EXISTS (' + @BeforeScheduleValues + N' EXCEPT ' + @RecoveredScheduleValues + N')
                   THEN 1 ELSE 0 END
                 OPTION (USE HINT (''DISABLE_OPTIMIZER_ROWGOAL''));
                 IF @Mismatch = 1
                    THROW 51821, ''The recovered schedule records did not match the backup.'', 1;';
    EXEC sys.sp_executesql @Sql;

    SET @Sql = N'UPDATE ' + @Run + N' SET RecoveredUtc = SYSUTCDATETIME() WHERE RunId = @RunId;';
    EXEC sys.sp_executesql @Sql, N'@RunId uniqueidentifier', @BackupRunId;

    IF @Action = 'COMMIT' COMMIT TRANSACTION;
    ELSE ROLLBACK TRANSACTION;
    SELECT @BackupRunId AS BackupRunId, @Phase AS RecoveredPhase, @Action AS Result, @WorkCount AS AssetsChecked;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
