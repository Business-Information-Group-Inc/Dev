DECLARE	  @ImportTemplate	VARCHAR(100)	= 'ADPEmpl'
		, @ImportId			VARCHAR(100)	= 'ADPEMPLTEST';

		
		

		DECLARE	  @Columns				NVARCHAR(MAX)
				, @ColumnDefinitions	NVARCHAR(MAX)
				, @CompareColumns		NVARCHAR(MAX)
				, @SQL					NVARCHAR(MAX);
		
		DECLARE @IMTD TABLE
			( ImportTemplate		VARCHAR(100)
			, Form					VARCHAR(100)
			, RecordType			VARCHAR(100)
			, Identifier			INT
			, DDFISeq				VARCHAR(100)
			, ColumnName			VARCHAR(100)
			, UserDefaultValue		VARCHAR(100)
			, OverrideValueYN		VARCHAR(100)
			, UseVistaDefaultYN		VARCHAR(100)
			, XRefName				VARCHAR(100)
			, RecColumn				VARCHAR(100)
			, UpdateValueYN			VARCHAR(100)
			, KeyFieldYN			VARCHAR(100))

		INSERT INTO @IMTD
			( ImportTemplate, Form, RecordType, Identifier, DDFISeq, ColumnName, UserDefaultValue, OverrideValueYN, UseVistaDefaultYN, XRefName, RecColumn, UpdateValueYN, KeyFieldYN)

		SELECT	  ImportTemplate	= IMTD.ImportTemplate
				, Form				= DDUD.Form
				, RecordType		= IMTD.RecordType
				, Identifier		= ISNULL(IMTD.Identifier,0)
				, DDFISeq			= DDFI.Seq
				, ColumnName		= DDUD.ColumnName
				, UserDefaultValue	= ISNULL(IMTD.UserDefault,'')
				, OverrideValueYN	= ISNULL(IMTD.OverrideYN,'N')
				, UseVistaDefaultYN	= CASE WHEN ISNULL(IMTD.DefaultValue,'') = '[Bidtek]' THEN 'Y' ELSE 'N' END
				, XRefName			= ISNULL(IMTD.XRefName,'')
				, RecColumn			= ISNULL(CAST(IMTD.RecColumn AS VARCHAR),'')
				, UpdateValueYN		= ISNULL(IMTD.UpdateValueYN,'N')
				, KeyFieldYN		= IMTD.UpdateKeyYN
		FROM IMTD
			LEFT JOIN IMTH with (nolock) on IMTH.ImportTemplate = IMTD.ImportTemplate 
			LEFT JOIN IMTR with (nolock) on IMTR.RecordType=IMTD.RecordType and IMTR.ImportTemplate = IMTD.ImportTemplate 
			LEFT JOIN DDUD with (nolock) on DDUD.Form = IMTR.Form and IMTD.Identifier=DDUD.Identifier
			LEFT JOIN DDDTShared with (nolock) on IMTD.Datatype = DDDTShared.Datatype
			LEFT JOIN sys.objects on DDUD.TableName = sys.objects.name 
			LEFT JOIN sys.columns on sys.objects.object_id =sys.columns.object_id and sys.columns.name = DDUD.ColumnName
			LEFT JOIN DDFIShared DDFI ON	DDUD.Form	= DDFI.Form AND DDUD.ColumnName = DDFI.ColumnName
		WHERE IMTD.ImportTemplate = @ImportTemplate;


/**************************************************************************
*	Create Import Work Edit Detail Temp Table							  *
**************************************************************************/
		IF OBJECT_ID('tempdb..#IMWE') IS NOT NULL
			DROP TABLE #IMWE;

		CREATE TABLE #IMWE
			( ImportTemplate	VARCHAR(100)
			, ImportId			VARCHAR(100)
			, RecordType		VARCHAR(100)
			, Form				VARCHAR(100)
			, RecordSeq			INT
			, ColumnName		VARCHAR(100)
			, UploadVal			VARCHAR(100));

		INSERT INTO #IMWE
			( ImportTemplate, ImportId, RecordType, Form, RecordSeq, ColumnName, UploadVal)

		SELECT	  IMWE.ImportTemplate
				, IMWE.ImportId
				, IMWE.RecordType
				, IMWE.Form
				, IMWE.RecordSeq
				, IMTD.ColumnName
				, UploadVal	= ISNULL(CAST(IMWE.UploadVal AS VARCHAR),'')
		FROM IMWEDetail IMWE
			LEFT JOIN @IMTD IMTD
				ON	IMWE.ImportTemplate	= IMTD.ImportTemplate
				AND IMWE.RecordType		= IMTD.RecordType
				AND IMWE.Form			= IMTD.Form
				AND IMWE.Identifier		= IMTD.Identifier
		WHERE	IMWE.ImportTemplate = @ImportTemplate
			AND IMWE.ImportId		= @ImportId;


/**************************************************************************
*	Create Temp Table with Base Columns								  *
**************************************************************************/
	IF OBJECT_ID('tempdb..#IMWEPivot') IS NOT NULL
		DROP TABLE #IMWEPivot;

	SELECT TOP (0)
		  ImportId			= IMWE.ImportId
		, ImportTemplate	= IMWE.ImportTemplate
		, Form				= IMWE.Form
		, RecordSeq			= IMWE.RecordSeq
	INTO #IMWEPivot
	FROM #IMWE IMWE;


/**************************************************************************
*	Build Dynamic Pivot Column Lists									  *
**************************************************************************/
	SELECT @Columns	=	STUFF((SELECT ',' + QUOTENAME(C.ColumnName) 
						FROM(SELECT DISTINCT ColumnName
						FROM #IMWE IMWE
						WHERE	IMWE.ImportId			= @ImportId
							AND IMWE.ImportTemplate		= @ImportTemplate
							AND IMWE.ColumnName			IS NOT NULL) C
						ORDER BY C.ColumnName FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)') , 1, 1, '');


	SELECT @ColumnDefinitions	=	STUFF((SELECT ',' + QUOTENAME(C.ColumnName) + ' NVARCHAR(MAX) NULL'
									FROM(SELECT DISTINCT ColumnName	
									FROM #IMWE IMWE
									WHERE	IMWE.ImportId			= @ImportId
										AND IMWE.ImportTemplate		= @ImportTemplate
										AND IMWE.ColumnName			IS NOT NULL) C
									ORDER BY C.ColumnName FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 1, '');


/**************************************************************************
*	Add Dynamic Columns to Temp Table									  *
**************************************************************************/
	SET @SQL = N'ALTER TABLE #IMWEPivot ADD ' + @ColumnDefinitions + ';';

	EXEC sys.sp_executesql @SQL;


/**************************************************************************
*	Insert Pivoted Data into Temp Table								  *
**************************************************************************/
	SET @SQL	= N'INSERT INTO #IMWEPivot
						( ImportId
						, ImportTemplate
						, Form
						, RecordSeq
						, ' + @Columns + ')'												+ CHAR(10)
				+ 'SELECT	  ImportId
							, ImportTemplate
							, Form
							, RecordSeq
							, ' + @Columns												+ CHAR(10)
				+ 'FROM
					(
						SELECT	  ImportId		= IMWE.ImportId
								, ImportTemplate	= IMWE.ImportTemplate
								, Form			= IMWE.Form
								, RecordSeq		= IMWE.RecordSeq
								, ColumnName		= IMWE.ColumnName
								, UploadVal		= CONVERT(NVARCHAR(MAX),IMWE.UploadVal)
						FROM #IMWE IMWE
						WHERE	IMWE.ImportId			= @ImportId
							AND IMWE.ImportTemplate		= @ImportTemplate
					) S
					PIVOT
					(
						MAX(UploadVal)
						FOR ColumnName IN (' + @Columns + ')
					) P;';

	EXEC sys.sp_executesql
		  @SQL
		, N'@ImportId VARCHAR(100), @ImportTemplate VARCHAR(100)'
		, @ImportId			= @ImportId
		, @ImportTemplate	= @ImportTemplate;


/**************************************************************************
*	Build List of Columns that Also Exist in bPREH					  *
**************************************************************************/
	SELECT @CompareColumns =
		STUFF(
			(
				SELECT
					',(''' + REPLACE(C.name, '''', '''''') + ''''
					+ ', CONVERT(NVARCHAR(MAX), P.' + QUOTENAME(C.name) + ') COLLATE DATABASE_DEFAULT'
					+ ', CONVERT(NVARCHAR(MAX), PREH.' + QUOTENAME(C.name) + ') COLLATE DATABASE_DEFAULT'
					+ ')'
				FROM tempdb.sys.columns C
					JOIN sys.columns PC
						ON	PC.object_id	= OBJECT_ID('dbo.bPREH')
						AND PC.name			= C.name
				WHERE	C.object_id		= OBJECT_ID('tempdb..#IMWEPivot')
					AND C.name			NOT IN
						( 'ImportId'
						, 'ImportTemplate'
						, 'Form'
						, 'RecordSeq'
						, 'PRCo'
						, 'Employee')
				ORDER BY C.column_id
				FOR XML PATH(''), TYPE
			).value('.', 'NVARCHAR(MAX)')
			, 1, 1, '');


/**************************************************************************
*	Compare Imported Values to bPREH									  *
**************************************************************************/
	SET @SQL = N'
SELECT	  ImportId				= P.ImportId
		, ImportTemplate		= P.ImportTemplate
		, Form					= P.Form
		, RecordSeq				= P.RecordSeq
		, PRCo					= P.[PRCo]
		, Employee				= P.[Employee]
/*		, PREHRecordStatus		= CASE WHEN PREH.Employee IS NULL THEN ''PREH Record Not Found'' ELSE ''Value Different'' END*/
		, ColumnName			= D.ColumnName
		, OldValue				= ISNULL(D.PREHVal,'''')
		, NewValue				= D.UploadVal
FROM #IMWEPivot P
	LEFT JOIN dbo.bPREH PREH
		ON	PREH.PRCo		= TRY_CONVERT(INT, P.[PRCo])
		AND PREH.Employee	= TRY_CONVERT(INT, P.[Employee])
	CROSS APPLY
		(
			VALUES ' + @CompareColumns + '
		) D
		(
			  ColumnName
			, UploadVal
			, PREHVal
		)
/*WHERE	ISNULL(NULLIF(RTRIM(D.UploadVal), ''''), ''<NULL>'') <> ISNULL(NULLIF(RTRIM(D.PREHVal), ''''), ''<NULL>'')*/
ORDER BY  P.ImportId
		, P.ImportTemplate
		, P.Form
		, P.RecordSeq
		, D.ColumnName;';

	EXEC sys.sp_executesql @SQL;
