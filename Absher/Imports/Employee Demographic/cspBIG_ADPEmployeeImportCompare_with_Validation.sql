USE [Viewpoint]
GO

SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROCEDURE [dbo].[cspBIG_ADPEmployeeImportCompare]
/*********************************************************************************************
Project:	ADP Employee Import
Author:		Jake Fisher, Business Information Group

Purpose:	Compares ADP employee import values from IMWEDetail to the existing employee
			values in bPREH.

			The imported values are pivoted into columns using the actual datatype of the
			corresponding Vista column.

			Date fields are displayed as MM/DD/YYYY HH:MM:SS.

			The procedure returns one row per employee field so the results can be used
			in a Crystal Report.

Change Log:
	20260728	JF	Initial Development.
	20260825	JF	Added PREH insert/update validation preview for Crystal report.
*********************************************************************************************/
    ( @ImportId			VARCHAR(100)
    , @PRCo				INT				= NULL
    , @Employee			INT				= NULL
    , @ChangesOnlyYN	CHAR(1)			= 'N'
    , @ErrorsOnlyYN		CHAR(1)			= 'N')

AS

BEGIN

	SET NOCOUNT ON;


/**************************************************************************
*	Setup Variables and Result Table									  *
**************************************************************************/
		DECLARE	  @ImportTemplate		VARCHAR(100)		= 'ADPEmpl'
				, @Columns				NVARCHAR(MAX)
				, @ColumnDefinitions	NVARCHAR(MAX)
				, @CompareColumns		NVARCHAR(MAX)
				, @SQL					NVARCHAR(MAX);


		IF OBJECT_ID('tempdb..#Results') IS NOT NULL
			DROP TABLE #Results;

		CREATE TABLE #Results
			( ImportId			VARCHAR(100)
			, ImportTemplate	VARCHAR(100)
			, Form				VARCHAR(100)
			, RecordSeq			INT
			, PRCo				INT
			, Employee			INT
			, Identifier		INT
			, ColumnName		VARCHAR(100)
			, ColumnDesc		VARCHAR(100)
			, OldValue			NVARCHAR(MAX)
			, NewValue			NVARCHAR(MAX)
			, ChangedFieldYN	CHAR(1)
            , NewEmployeeYN     CHAR(1));

/**************************************************************************
*	Get Import Template Field Setup									  *
**************************************************************************/
	IF OBJECT_ID('tempdb..#IMTD') IS NOT NULL
		DROP TABLE #IMTD;
		
	CREATE TABLE #IMTD
		( ImportTemplate		VARCHAR(100)
		, Form					VARCHAR(100)
		, RecordType			VARCHAR(100)
		, Identifier			INT
		, ColumnName			VARCHAR(100)
		, ColumnDesc			VARCHAR(100)
		, UserDefaultValue		VARCHAR(100)
		, OverrideValueYN		VARCHAR(100)
		, UseVistaDefaultYN		VARCHAR(100)
		, XRefName				VARCHAR(100)
		, RecColumn				VARCHAR(100)
		, UpdateValueYN			VARCHAR(100)
		, KeyFieldYN			VARCHAR(100)
		, DataType				VARCHAR(100))

	INSERT INTO #IMTD
		( ImportTemplate, Form, RecordType, Identifier, ColumnName, ColumnDesc, UserDefaultValue, OverrideValueYN, UseVistaDefaultYN, XRefName, RecColumn, UpdateValueYN, KeyFieldYN, DataType)

	SELECT DISTINCT
		  ImportTemplate	= IMTD.ImportTemplate
		, Form				= DDUD.Form
		, RecordType		= IMTD.RecordType
		, Identifier		= ISNULL(IMTD.Identifier,0)
		, ColumnName		= DDUD.ColumnName
		, ColumnDesc		= DDUD.Description
		, UserDefaultValue	= ISNULL(IMTD.UserDefault,'')
		, OverrideValueYN	= ISNULL(IMTD.OverrideYN,'N')
		, UseVistaDefaultYN	= CASE WHEN ISNULL(IMTD.DefaultValue,'') = '[Bidtek]' THEN 'Y' ELSE 'N' END
		, XRefName			= ISNULL(IMTD.XRefName,'')
		, RecColumn			= ISNULL(CAST(IMTD.RecColumn AS VARCHAR),'')
		, UpdateValueYN		= ISNULL(IMTD.UpdateValueYN,'N')
		, KeyFieldYN		= IMTD.UpdateKeyYN
		, DataType			= CASE	WHEN ST.name IN ('varchar','char','varbinary','binary') THEN ST.name + '(' + CASE WHEN SC.max_length = -1 THEN 'MAX' ELSE CONVERT(VARCHAR(10),SC.max_length) END + ')'
									WHEN ST.name IN ('nvarchar','nchar') THEN ST.name + '(' + CASE WHEN SC.max_length = -1 THEN 'MAX' ELSE CONVERT(VARCHAR(10),SC.max_length / 2) END + ')'
									WHEN ST.name IN ('decimal','numeric') THEN ST.name + '(' + CONVERT(VARCHAR(10),SC.precision) + ',' + CONVERT(VARCHAR(10),SC.scale) + ')'
									WHEN ST.name IN ('datetime2','datetimeoffset','time') THEN ST.name + '(' + CONVERT(VARCHAR(10),SC.scale) + ')'
									WHEN ST.name = 'float' THEN ST.name + '(' + CONVERT(VARCHAR(10),SC.precision) + ')' ELSE ST.name END
	FROM IMTD
		LEFT JOIN IMTH with (nolock)
			ON	IMTH.ImportTemplate = IMTD.ImportTemplate 
		LEFT JOIN IMTR with (nolock)
			ON	IMTR.RecordType		= IMTD.RecordType
			AND IMTR.ImportTemplate	= IMTD.ImportTemplate 
		LEFT JOIN DDUD with (nolock)
			ON	DDUD.Form			= IMTR.Form
			AND IMTD.Identifier		= DDUD.Identifier
		LEFT JOIN DDDTShared with (nolock)
			ON	IMTD.Datatype		= DDDTShared.Datatype
		LEFT JOIN sys.objects SO
			ON	DDUD.TableName		= SO.name 
		LEFT JOIN sys.columns SC
			ON	SO.object_id		= SC.object_id
			AND SC.name				= DDUD.ColumnName
		LEFT JOIN sys.types ST
			ON	SC.system_type_id	= ST.system_type_id
			AND ST.user_type_id		= ST.system_type_id
		LEFT JOIN DDFIShared DDFI
			ON	DDUD.Form			= DDFI.Form
			AND DDUD.ColumnName		= DDFI.ColumnName
	WHERE IMTD.ImportTemplate = @ImportTemplate
		AND (IMTD.UpdateValueYN = 'Y' OR IMTD.UpdateKeyYN = 'Y' );
	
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
			, Identifier		INT
			, ColumnName		VARCHAR(100)
			, ColumnDesc		VARCHAR(100)
			, DataType			VARCHAR(100)
			, UploadVal			VARCHAR(100));

		INSERT INTO #IMWE
			( ImportTemplate, ImportId, RecordType, Form, RecordSeq, Identifier, ColumnName, ColumnDesc, DataType, UploadVal)

		SELECT	  IMWE.ImportTemplate
				, IMWE.ImportId
				, IMWE.RecordType
				, IMWE.Form
				, IMWE.RecordSeq
				, IMWE.Identifier
				, IMTD.ColumnName
				, IMTD.ColumnDesc
				, IMTD.DataType
				, UploadVal		= CONVERT(NVARCHAR(MAX),IMWE.UploadVal)
		FROM IMWEDetail IMWE
			JOIN #IMTD IMTD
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


	SELECT @ColumnDefinitions	=	STUFF((SELECT ',' + QUOTENAME(C.ColumnName) + ' ' + C.DataType + ' NULL'
									FROM(SELECT DISTINCT ColumnName, DataType
									FROM #IMWE IMWE
									WHERE	IMWE.ImportId			= @ImportId
										AND IMWE.ImportTemplate		= @ImportTemplate
										AND IMWE.ColumnName			IS NOT NULL) C
									ORDER BY C.ColumnName FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 1, '');


/**************************************************************************
*	Return Empty Result When No Import Columns Were Found				  *
**************************************************************************/
		IF ISNULL(@Columns,'') = ''
			OR ISNULL(@ColumnDefinitions,'') = ''
			BEGIN

				SELECT	  ImportId
						, ImportTemplate
						, Form
						, RecordSeq
						, PRCo
						, Employee
						, Identifier
						, ColumnName
						, ColumnDesc
						, OldValue
						, NewValue
				FROM #Results;

				RETURN;

			END;

/**************************************************************************
*	Add Dynamic Columns to Temp Table									  *
**************************************************************************/
	SET @SQL = N'ALTER TABLE #IMWEPivot ADD ' + @ColumnDefinitions + ';';

	EXEC sys.sp_executesql @SQL;


/**************************************************************************
*	Insert Pivoted Data into Temp Table								  *
**************************************************************************/
	SET @SQL	= N'INSERT INTO #IMWEPivot'+CHAR(10)
				+ '( ImportId, ImportTemplate, Form, RecordSeq, ' + @Columns + ')'	+ CHAR(10)
				+ 'SELECT	  ImportId
							, ImportTemplate
							, Form
							, RecordSeq
							, ' + @Columns												+ CHAR(10)
				+ 'FROM(SELECT	  ImportId			= IMWE.ImportId
								, ImportTemplate	= IMWE.ImportTemplate
								, Form				= IMWE.Form
								, RecordSeq			= IMWE.RecordSeq
								, ColumnName		= IMWE.ColumnName
								, UploadVal			= CONVERT(NVARCHAR(MAX),IMWE.UploadVal)
						FROM #IMWE IMWE
						WHERE	IMWE.ImportId			= @ImportId
							AND IMWE.ImportTemplate		= @ImportTemplate) S
					PIVOT(MAX(UploadVal) FOR ColumnName IN (' + @Columns + ')) P;';

	EXEC sys.sp_executesql
		  @SQL
		, N'@ImportId VARCHAR(100), @ImportTemplate VARCHAR(100)'
		, @ImportId			= @ImportId
		, @ImportTemplate	= @ImportTemplate;


/**************************************************************************
*	Build List of Columns that Also Exist in bPREH					  *
**************************************************************************/
SELECT @CompareColumns	= STUFF((SELECT ',(''' + REPLACE(C.name, '''', '''''') + '''' + ', '
							+ CASE
								WHEN PT.name IN ('date','datetime','datetime2','smalldatetime')
									THEN 'CONVERT(NVARCHAR(10), P.' + QUOTENAME(C.name) + ', 101) COLLATE DATABASE_DEFAULT'
								ELSE 'CONVERT(NVARCHAR(MAX), P.' + QUOTENAME(C.name) + ') COLLATE DATABASE_DEFAULT'
							  END + ', '
							+ CASE
								WHEN PT.name IN ('date','datetime','datetime2','smalldatetime')
									THEN 'CONVERT(NVARCHAR(10), PREH.' + QUOTENAME(C.name) + ', 101) COLLATE DATABASE_DEFAULT'
								ELSE 'CONVERT(NVARCHAR(MAX), PREH.' + QUOTENAME(C.name) + ') COLLATE DATABASE_DEFAULT'
							  END + ')'
				FROM tempdb.sys.columns C
					JOIN sys.columns PC
						ON	PC.object_id	= OBJECT_ID('dbo.bPREH')
						AND PC.name			= C.name
					JOIN sys.types PT
						ON	PC.system_type_id	= PT.system_type_id
						AND PT.user_type_id		= PT.system_type_id
				WHERE	C.object_id		= OBJECT_ID('tempdb..#IMWEPivot')
					AND C.name			NOT IN
						( 'ImportId'
						, 'ImportTemplate'
						, 'Form'
						, 'RecordSeq'
						, 'ColumnDesc')
				ORDER BY C.column_id
				FOR XML PATH(''), TYPE
			).value('.', 'NVARCHAR(MAX)')
			, 1, 1, '');


/**************************************************************************
*	Compare Imported Values to bPREH									  *
**************************************************************************/
	SET @SQL	= N'INSERT INTO #Results( ImportId, ImportTemplate, Form, RecordSeq, PRCo, Employee, Identifier, ColumnName, ColumnDesc, OldValue, NewValue, ChangedFieldYN, NewEmployeeYN)'+CHAR(10)
				+ 'SELECT DISTINCT ImportId			= P.ImportId
							, ImportTemplate	= P.ImportTemplate
							, Form				= P.Form
							, RecordSeq			= P.RecordSeq
							, PRCo				= TRY_CONVERT(INT,P.[PRCo])
							, Employee			= TRY_CONVERT(INT,P.[Employee])
							, Identifier		= I.Identifier
							, ColumnName		= D.ColumnName
							, ColumnDesc		= I.ColumnDesc
							, OldValue			= ISNULL(D.PREHVal,'''')
							, NewValue			= ISNULL(D.UploadVal,'''')
							, ChangedFieldYN	= CASE WHEN ISNULL(D.PREHVal,'''') <> ISNULL(D.UploadVal,'''') THEN ''Y'' ELSE ''N'' END
                            , NewEmployeeYN		= CASE WHEN PREH.PRCo IS NULL THEN ''Y'' ELSE ''N'' END
					FROM #IMWEPivot P
						LEFT JOIN dbo.bPREH PREH
							ON	PREH.PRCo		= TRY_CONVERT(INT,P.[PRCo])
							AND PREH.Employee	= TRY_CONVERT(INT,P.[Employee])
						CROSS APPLY(VALUES ' + @CompareColumns + ') D (ColumnName, UploadVal, PREHVal)
						OUTER APPLY(
							SELECT TOP 1
								  Identifier	= IMWE.Identifier
								, ColumnDesc	= IMWE.ColumnDesc
							FROM #IMWE IMWE
							WHERE	IMWE.ImportId			= P.ImportId
								AND IMWE.ImportTemplate		= P.ImportTemplate
								AND IMWE.Form				= P.Form
								AND IMWE.RecordSeq			= P.RecordSeq
								AND IMWE.ColumnName			= D.ColumnName
							ORDER BY  CASE WHEN IMWE.Identifier = 0 THEN 0 ELSE 1 END
									, IMWE.Identifier
						) I;';

	EXEC sys.sp_executesql @SQL;


/**************************************************************************
*   Build PREH Validation Source                                         *
**************************************************************************/
    IF OBJECT_ID('tempdb..#ValidationUpdated') IS NOT NULL
        DROP TABLE #ValidationUpdated;

    SELECT DISTINCT
          ImportId
        , ImportTemplate
        , Form
        , RecordSeq
        , ColumnName
    INTO #ValidationUpdated
    FROM #IMWE;


    IF OBJECT_ID('tempdb..#ValidationSource') IS NOT NULL
        DROP TABLE #ValidationSource;

    CREATE TABLE #ValidationSource
        ( ImportId                  VARCHAR(100)
        , ImportTemplate            VARCHAR(100)
        , Form                      VARCHAR(100)
        , RecordSeq                 INT
        , PRCo                      INT
        , Employee                  INT
        , ExistingKeyID             BIGINT
        , ActionType                VARCHAR(10)
        , SortName                  NVARCHAR(4000)
        , Country                   NVARCHAR(4000)
        , State                     NVARCHAR(4000)
        , EmailPAYGSumYN            NVARCHAR(4000)
        , Email1095CYN              NVARCHAR(4000)
        , EmailW2YN                 NVARCHAR(4000)
        , EmailT4YN                 NVARCHAR(4000)
        , SSN                       NVARCHAR(4000)
        , Race                      NVARCHAR(4000)
        , PRGroup                   NVARCHAR(4000)
        , PRDept                    NVARCHAR(4000)
        , Craft                     NVARCHAR(4000)
        , Class                     NVARCHAR(4000)
        , InsCode                   NVARCHAR(4000)
        , TaxState                  NVARCHAR(4000)
        , UnempState                NVARCHAR(4000)
        , InsState                  NVARCHAR(4000)
        , LocalCode                 NVARCHAR(4000)
        , WOTaxState                NVARCHAR(4000)
        , WOLocalCode               NVARCHAR(4000)
        , GLCo                      NVARCHAR(4000)
        , JCCo                      NVARCHAR(4000)
        , Job                       NVARCHAR(4000)
        , Crew                      NVARCHAR(4000)
        , EarnCode                  NVARCHAR(4000)
        , OTSched                   NVARCHAR(4000)
        , OccupCat                  NVARCHAR(4000)
        , DirDeposit                NVARCHAR(4000)
        , RoutingId                 NVARCHAR(4000)
        , BankAcct                  NVARCHAR(4000)
        , AcctType                  NVARCHAR(4000)
        , PayMethodDelivery         NVARCHAR(4000)
        , Email                     NVARCHAR(4000)
        , SeparationReason          NVARCHAR(4000)
        , CAProgramAccount          NVARCHAR(4000)
        , TimesheetRevGroup         NVARCHAR(4000)
        , PAYGIncomeType            NVARCHAR(4000)
        , IncomeStreamCountry       NVARCHAR(4000)
        , HireDate                  NVARCHAR(4000)
        , RecentRehireDate          NVARCHAR(4000)
        , TermDate                  NVARCHAR(4000)
        , APVendorGroup             NVARCHAR(4000)
        , APVendor                  NVARCHAR(4000)
        , GenderIdentity            NVARCHAR(4000)
        , GenderIdentityOther       NVARCHAR(4000)
        , DentalBenefitsCode        NVARCHAR(4000));


    DECLARE   @ValidationSelect      NVARCHAR(MAX)
            , @ValidationColumns     NVARCHAR(MAX);

    DECLARE @ValidationColumnList TABLE
        ( Seq           INT IDENTITY(1,1)
        , ColumnName    SYSNAME);

    INSERT INTO @ValidationColumnList (ColumnName)
    VALUES  ('SortName')
          , ('Country')
          , ('State')
          , ('EmailPAYGSumYN')
          , ('Email1095CYN')
          , ('EmailW2YN')
          , ('EmailT4YN')
          , ('SSN')
          , ('Race')
          , ('PRGroup')
          , ('PRDept')
          , ('Craft')
          , ('Class')
          , ('InsCode')
          , ('TaxState')
          , ('UnempState')
          , ('InsState')
          , ('LocalCode')
          , ('WOTaxState')
          , ('WOLocalCode')
          , ('GLCo')
          , ('JCCo')
          , ('Job')
          , ('Crew')
          , ('EarnCode')
          , ('OTSched')
          , ('OccupCat')
          , ('DirDeposit')
          , ('RoutingId')
          , ('BankAcct')
          , ('AcctType')
          , ('PayMethodDelivery')
          , ('Email')
          , ('SeparationReason')
          , ('CAProgramAccount')
          , ('TimesheetRevGroup')
          , ('PAYGIncomeType')
          , ('IncomeStreamCountry')
          , ('HireDate')
          , ('RecentRehireDate')
          , ('TermDate')
          , ('APVendorGroup')
          , ('APVendor')
          , ('GenderIdentity')
          , ('GenderIdentityOther')
          , ('DentalBenefitsCode');

    SELECT @ValidationColumns = STUFF((SELECT ', ' + QUOTENAME(ColumnName)
                                      FROM @ValidationColumnList
                                      ORDER BY Seq
                                      FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 2, '');

    SELECT @ValidationSelect = STUFF((SELECT ',' + CHAR(10)
                        + CASE WHEN EXISTS (SELECT 1
                                           FROM tempdb.sys.columns C
                                           WHERE C.object_id = OBJECT_ID('tempdb..#IMWEPivot')
                                             AND C.name = V.ColumnName)
                            THEN 'CASE WHEN EXISTS (SELECT 1 FROM #IMWE W WHERE W.ImportId = P.ImportId AND W.ImportTemplate = P.ImportTemplate AND W.Form = P.Form AND W.RecordSeq = P.RecordSeq AND W.ColumnName = '''
                               + REPLACE(V.ColumnName,'''','''''') + ''') THEN CONVERT(NVARCHAR(4000),P.' + QUOTENAME(V.ColumnName) + ') ELSE CONVERT(NVARCHAR(4000),PREH.' + QUOTENAME(V.ColumnName) + ') END AS ' + QUOTENAME(V.ColumnName)
                            ELSE 'CONVERT(NVARCHAR(4000),PREH.' + QUOTENAME(V.ColumnName) + ') AS ' + QUOTENAME(V.ColumnName)
                          END
                    FROM @ValidationColumnList V
                    ORDER BY V.Seq
                    FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 1, '');

    SET @SQL = N'INSERT INTO #ValidationSource
        ( ImportId, ImportTemplate, Form, RecordSeq, PRCo, Employee, ExistingKeyID, ActionType, ' + @ValidationColumns + ')' + CHAR(10)
        + 'SELECT    P.ImportId
                  , P.ImportTemplate
                  , P.Form
                  , P.RecordSeq
                  , TRY_CONVERT(INT,P.[PRCo])
                  , TRY_CONVERT(INT,P.[Employee])
                  , PREH.KeyID
                  , CASE WHEN PREH.KeyID IS NULL THEN ''INSERT'' ELSE ''UPDATE'' END
                  ,' + @ValidationSelect + CHAR(10)
        + 'FROM #IMWEPivot P
            LEFT JOIN dbo.bPREH PREH
                ON  PREH.PRCo     = TRY_CONVERT(INT,P.[PRCo])
                AND PREH.Employee = TRY_CONVERT(INT,P.[Employee]);';

    EXEC sys.sp_executesql @SQL;


/**************************************************************************
*   PREH Trigger Validation Preview                                      *
**************************************************************************/
    IF OBJECT_ID('tempdb..#ValidationErrors') IS NOT NULL
        DROP TABLE #ValidationErrors;

    CREATE TABLE #ValidationErrors
        ( ImportId          VARCHAR(100)
        , ImportTemplate    VARCHAR(100)
        , Form              VARCHAR(100)
        , RecordSeq         INT
        , PRCo              INT
        , Employee          INT
        , ActionType        VARCHAR(10)
        , Validation        VARCHAR(100)
        , ColumnName        VARCHAR(100)
        , ErrorMessage      VARCHAR(500));


    /**************************************************************************
    * Insert Trigger Validations - btPREHi                                  *
    **************************************************************************/
    INSERT INTO #ValidationErrors
        ( ImportId, ImportTemplate, Form, RecordSeq, PRCo, Employee, ActionType, Validation, ColumnName, ErrorMessage)
    SELECT V.ImportId, V.ImportTemplate, V.Form, V.RecordSeq, V.PRCo, V.Employee, V.ActionType
         , E.Validation, E.ColumnName, E.ErrorMessage
    FROM #ValidationSource V
        CROSS APPLY
        (
            SELECT 'PR Company', 'PRCo', 'Invalid PR Company#'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bPRCO C WITH (NOLOCK) WHERE C.PRCo = V.PRCo)

            UNION ALL
            SELECT 'PR Employee', 'Employee', 'Invalid PR Employee# must be between 1 and 999999'
            WHERE V.Employee NOT BETWEEN 1 AND 999999

            UNION ALL
            SELECT 'Sort Name', 'SortName', 'Sort Name must be uppercase'
            WHERE V.SortName <> UPPER(V.SortName)

            UNION ALL
            SELECT 'Sort Name', 'SortName', 'Sort Name must be unique'
            WHERE EXISTS (SELECT 1 FROM dbo.bPREH P WITH (NOLOCK)
                          WHERE P.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),P.SortName) = V.SortName)

            UNION ALL
            SELECT 'Country', 'Country', 'Invalid Country'
            WHERE NULLIF(V.Country,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCountry C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.Country) = V.Country)

            UNION ALL
            SELECT 'State', 'State', 'Invalid Country and State combination'
            WHERE NULLIF(V.State,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1
                              FROM dbo.bHQCO HQCO WITH (NOLOCK)
                              JOIN dbo.bHQST HQST WITH (NOLOCK)
                                ON HQST.Country = ISNULL(NULLIF(V.Country,''), HQCO.DefaultCountry)
                               AND CONVERT(NVARCHAR(4000),HQST.State) = V.State
                              WHERE HQCO.HQCo = V.PRCo)

            UNION ALL
            SELECT 'PAYG Email', 'EmailPAYGSumYN', 'PAYG Summary emailing is only allowed in AU Countries.'
            WHERE V.EmailPAYGSumYN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT '1095C Email', 'Email1095CYN', '1095C emailing is only allowed in US Countries.'
            WHERE V.Email1095CYN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'US')

            UNION ALL
            SELECT 'W2 Email', 'EmailW2YN', 'W2 emailing is only allowed in US Countries.'
            WHERE V.EmailW2YN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'US')

            UNION ALL
            SELECT 'T4 Email', 'EmailT4YN', 'T4 Slip emailing is only allowed in CA Countries.'
            WHERE V.EmailT4YN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'CA')

            UNION ALL
            SELECT 'SSN', 'SSN', 'Duplicate SSN within company - Existing PRCo: ' + CONVERT(VARCHAR(10),DUP.PRCo) + ', Employee: ' + CONVERT(VARCHAR(20),DUP.Employee)
            FROM(SELECT TOP 1 P.PRCo , P.Employee FROM dbo.bPREH P WITH (NOLOCK) JOIN dbo.bHQCO H WITH (NOLOCK) ON H.HQCo = V.PRCo WHERE	P.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),P.SSN) = V.SSN
                AND (H.DefaultCountry <> 'AU' OR V.SSN NOT IN ( '333-333-333' , '444-444-444' , '111-111-111' , '000-000-000' , '987-654-321') )
                ORDER BY P.Employee) DUP

            UNION ALL
            SELECT 'Race', 'Race', 'Invalid Race Code'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bPRRC R WITH (NOLOCK)
                              WHERE R.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),R.Race) = V.Race)

            UNION ALL
            SELECT 'PR Group', 'PRGroup', CASE WHEN V.PRGroup IS NULL THEN 'PR Group cannot be blank' ELSE 'Invalid PR Group' END
            WHERE V.PRGroup IS NULL 
                OR NOT EXISTS(SELECT 1 FROM dbo.bPRGR G WITH (NOLOCK) WHERE G.PRCo = V.PRCo AND G.PRGroup = TRY_CONVERT(INT,V.PRGroup))

            UNION ALL
            SELECT 'PR Department', 'PRDept', 'Invalid PR Department'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bPRDP D WITH (NOLOCK)
                              WHERE D.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),D.PRDept) = V.PRDept)

            UNION ALL
            SELECT 'Craft', 'Craft', 'Invalid Craft'
            WHERE NULLIF(V.Craft,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRCM C WITH (NOLOCK)
                              WHERE C.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),C.Craft) = V.Craft)

            UNION ALL
            SELECT 'Craft/Class', 'Class', 'Missing Craft'
            WHERE NULLIF(V.Craft,'') IS NULL AND NULLIF(V.Class,'') IS NOT NULL

            UNION ALL 
            SELECT 'Craft/Class', 'Class', 'Invalid Craft/Class combination - Craft: '+ ISNULL(V.Craft,'<blank>')+ ', Class: '+ ISNULL(V.Class,'<blank>')
            WHERE	V.Class IS NOT NULL
	            AND NOT EXISTS(SELECT 1 FROM dbo.bPRCC CC WITH (NOLOCK) WHERE	CC.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),CC.Craft) = V.Craft AND CONVERT(NVARCHAR(4000),CC.Class) = V.Class)

            UNION ALL
            SELECT 'Insurance Code', 'InsCode', 'Invalid Insurance Code'
            WHERE NULLIF(V.InsCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQIC I WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),I.InsCode) = V.InsCode)

            UNION ALL
            SELECT 'Tax State', 'TaxState', 'Invalid Tax State'
            WHERE NULLIF(V.TaxState,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.TaxState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Unemployment State', 'UnempState', 'Invalid Unemployment State'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.UnempState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Insurance State', 'InsState', 'Invalid Insurance State'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.InsState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Local Code', 'LocalCode', 'Invalid Local Code'
            WHERE NULLIF(V.LocalCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRLI L WITH (NOLOCK)
                              WHERE L.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),L.LocalCode) = V.LocalCode)

            UNION ALL
            SELECT 'Work Office Tax State', 'WOTaxState', 'Invalid Work Office Tax State'
            WHERE NULLIF(V.WOTaxState,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.WOTaxState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Work Office Local Code', 'WOLocalCode', 'Invalid Work Office Local Code'
            WHERE NULLIF(V.WOLocalCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRLI L WITH (NOLOCK)
                              WHERE L.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),L.LocalCode) = V.WOLocalCode)

            UNION ALL
            SELECT 'GL Company', 'GLCo', 'Invalid GL Company'
            WHERE NULLIF(V.GLCo,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bGLCO C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.GLCo) = V.GLCo)

            UNION ALL
            SELECT 'JC Company', 'JCCo', 'Invalid JC Company'
            WHERE NULLIF(V.JCCo,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bJCCO C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.JCCo) = V.JCCo)

            UNION ALL
            SELECT 'Job', 'Job', 'Invalid Job'
            WHERE NULLIF(V.Job,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bJCJM J WITH (NOLOCK)
                              WHERE CONVERT(NVARCHAR(4000),J.JCCo) = V.JCCo AND CONVERT(NVARCHAR(4000),J.Job) = V.Job)

            UNION ALL
            SELECT 'Crew', 'Crew', 'Invalid Crew'
            WHERE NULLIF(V.Crew,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRCR C WITH (NOLOCK)
                              WHERE C.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),C.Crew) = V.Crew)

            UNION ALL
            SELECT 'Earnings Code', 'EarnCode', 'Invalid Earnings Code'
            WHERE NOT EXISTS (SELECT 1 FROM dbo.bPREC E WITH (NOLOCK)
                              WHERE E.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),E.EarnCode) = V.EarnCode)

            UNION ALL
            SELECT 'OT Schedule', 'OTSched', 'Invalid OT Schedule'
            WHERE NULLIF(V.OTSched,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPROT O WITH (NOLOCK)
                              WHERE O.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),O.OTSched) = V.OTSched)

            UNION ALL
            SELECT 'Occupational Category', 'OccupCat', 'Invalid Occupational Category'
            WHERE NULLIF(V.OccupCat,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPROP O WITH (NOLOCK)
                              WHERE O.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),O.OccupCat) = V.OccupCat)

            UNION ALL
            SELECT 'Direct Deposit', 'DirDeposit', 'Routing Transit#, Bank Acct, and Account Type are required with PreNote or Active Direct Deposits'
            WHERE V.DirDeposit IN ('P','A')
              AND (NULLIF(V.RoutingId,'') IS NULL OR NULLIF(V.BankAcct,'') IS NULL OR NULLIF(V.AcctType,'') IS NULL)

            UNION ALL
            SELECT 'Direct Deposit', 'AcctType', 'Direct Deposit Account Type must be ''C'' or ''S'''
            WHERE V.DirDeposit IN ('P','A') AND V.AcctType NOT IN ('C','S')

            UNION ALL
            SELECT 'Email', 'Email', 'Email address is required to enable emailing of pay stubs or tax documents.'
            WHERE (V.PayMethodDelivery <> 'N' OR V.Email1095CYN <> 'N' OR V.EmailW2YN <> 'N' OR V.EmailPAYGSumYN <> 'N' OR V.EmailT4YN <> 'N')
              AND NULLIF(V.Email,'') IS NULL

            UNION ALL
            SELECT 'Separation Reason', 'SeparationReason', 'Separation Reason is not one of the available choices.'
            WHERE NULLIF(V.SeparationReason,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK)
                              WHERE D.ComboType = 'PRSeparationReason' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.SeparationReason)

            UNION ALL
            SELECT 'CA Program Account', 'CAProgramAccount', 'Invalid CAProgramAccount'
            WHERE NULLIF(V.CAProgramAccount,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vPRCAProgramAccounts A WITH (NOLOCK)
                              WHERE A.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),A.CAProgramAccount) = V.CAProgramAccount)

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Invalid Timesheet Reviewer Group'
            WHERE NULLIF(V.TimesheetRevGroup,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK)
                              WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup)

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Inactive Timesheet Reviewer Group'
            WHERE EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK)
                          WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup AND R.Active = 'N')

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Reviewer Group must be a ReviewerGroupType of Timesheet'
            WHERE EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK)
                          WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup AND R.ReviewerGroupType <> 2)

            UNION ALL
            SELECT 'PAYG Income Type', 'PAYGIncomeType', 'PAYG Income Type is available only in AU Companies'
            WHERE NULLIF(V.PAYGIncomeType,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT 'PAYG Income Type', 'PAYGIncomeType', 'PAYG Income Type must be one of the following: ' + SUBSTRING((SELECT ',' + CONVERT(VARCHAR(255),DatabaseValue) FROM dbo.vDDCI WHERE ComboType = 'PRAUPAYGIncomeType' FOR XML PATH('')),2,255)
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK)
                              WHERE D.ComboType = 'PRAUPAYGIncomeType' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.PAYGIncomeType)

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Income Stream Country Code is available only in AU Companies'
            WHERE NULLIF(V.IncomeStreamCountry,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Valid Income Stream Country Code is required for any Working Holiday Maker employee'
            WHERE V.PAYGIncomeType = 'H'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND (NOT EXISTS (SELECT 1 FROM dbo.vCountryCodesISO3166 I WITH (NOLOCK) WHERE I.Alpha2Code = V.IncomeStreamCountry)
                   OR V.IncomeStreamCountry IN ('AU','CC','CX','HM','NF'))

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Income Stream Country Code must be null for any Salary and Wage employee'
            WHERE V.PAYGIncomeType = 'S' AND NULLIF(V.IncomeStreamCountry,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')

            UNION ALL
            SELECT 'SSN Format', 'SSN', 'Invalid SSN: ' + ISNULL(V.SSN,'') + ' not in format xxx-xx-xxxx where x is a digit'
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')
              AND V.SSN NOT LIKE '[0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'SSN Format', 'SSN', 'Invalid SSN/SIN/TFN format: ' + ISNULL(V.SSN,'')
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry IN ('CA','AU'))
              AND V.SSN NOT LIKE '[0-9][0-9][0-9]-[0-9][0-9][0-9]-[0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Routing Number', 'RoutingId', 'Invalid Routing #: ' + ISNULL(V.RoutingId,'') + ' not 9 digits'
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')
              AND NULLIF(V.RoutingId,'') IS NOT NULL
              AND V.RoutingId NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Routing Number', 'RoutingId', 'Invalid BSB #: ' + ISNULL(V.RoutingId,'') + ' not 6 digits'
            WHERE EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND NULLIF(V.RoutingId,'') IS NOT NULL
              AND V.RoutingId NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' over 17 characters'
            WHERE LEN(V.BankAcct) > 17
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' over 12 characters'
            WHERE LEN(V.BankAcct) > 12
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'CA')

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' contains characters other than hyphens or alphanumerics'
            WHERE PATINDEX('%[^0-9a-zA-Z-]%',V.BankAcct) <> 0
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')

            UNION ALL
            SELECT 'Gender Identity', 'GenderIdentityOther', 'GenderIdentityOther value required when GenderIdentity = O.'
            WHERE V.GenderIdentity = 'O' AND NULLIF(V.GenderIdentityOther,'') IS NULL

            UNION ALL
            SELECT 'Gender Identity', 'GenderIdentityOther', 'GenderIdentityOther should be null when GenderIdentity is not O.'
            WHERE V.GenderIdentity <> 'O' AND NULLIF(V.GenderIdentityOther,'') IS NOT NULL

            UNION ALL
            SELECT 'AP Vendor', 'APVendor', 'AP Vendor is already assigned to a different employee.'
            WHERE NULLIF(V.APVendor,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bPREH P WITH (NOLOCK)
                          WHERE CONVERT(NVARCHAR(4000),P.APVendorGroup) = V.APVendorGroup
                            AND CONVERT(NVARCHAR(4000),P.APVendor) = V.APVendor
                            AND P.Employee <> V.Employee)

            UNION ALL
            SELECT 'T4 Dental Benefits', 'DentalBenefitsCode', 'Dental Benefits Code (T4) is available only in CA Companies'
            WHERE NULLIF(V.DentalBenefitsCode,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'CA')

            UNION ALL
            SELECT 'T4 Dental Benefits', 'DentalBenefitsCode', 'Dental Benefits Code (T4) must be either null or one of the following: ' + SUBSTRING((SELECT ', ' + CONVERT(VARCHAR(255),DatabaseValue) FROM dbo.vDDCI WHERE ComboType = 'PRT4DentalBenefits' FOR XML PATH('')),3,255)
            WHERE NULLIF(V.DentalBenefitsCode,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'CA')
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK)
                              WHERE D.ComboType = 'PRT4DentalBenefits' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.DentalBenefitsCode)
        ) E (Validation, ColumnName, ErrorMessage)
    WHERE V.ActionType = 'INSERT';


    /**************************************************************************
    * Update Trigger Validations - btPREHu                                  *
    **************************************************************************/
    INSERT INTO #ValidationErrors
        ( ImportId, ImportTemplate, Form, RecordSeq, PRCo, Employee, ActionType, Validation, ColumnName, ErrorMessage)
    SELECT V.ImportId, V.ImportTemplate, V.Form, V.RecordSeq, V.PRCo, V.Employee, V.ActionType
         , E.Validation, E.ColumnName, E.ErrorMessage
    FROM #ValidationSource V
        JOIN dbo.bPREH P WITH (NOLOCK)
            ON  P.KeyID = V.ExistingKeyID
        CROSS APPLY
        (
            SELECT 'Sort Name', 'SortName', 'Sort Name must be uppercase'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SortName')
              AND ISNULL(V.SortName,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SortName),'')
              AND V.SortName <> UPPER(V.SortName)

            UNION ALL
            SELECT 'Sort Name', 'SortName', 'Sort Name is not unique'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SortName')
              AND ISNULL(V.SortName,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SortName),'')
              AND EXISTS (SELECT 1 FROM dbo.bPREH X WITH (NOLOCK)
                          WHERE X.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),X.SortName) = V.SortName AND X.KeyID <> V.ExistingKeyID)

            UNION ALL
            SELECT 'Country', 'Country', 'Invalid Country'
            WHERE ISNULL(V.Country,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Country),'')
              AND NULLIF(V.Country,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCountry C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.Country) = V.Country)

            UNION ALL
            SELECT 'Country/State', 'State', 'Invalid Country and State combination'
            WHERE (EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('State','Country')))
              AND (ISNULL(V.State,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.State),'') OR ISNULL(V.Country,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Country),''))
              AND NULLIF(V.State,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = ISNULL(NULLIF(V.Country,''),H.DefaultCountry) AND CONVERT(NVARCHAR(4000),S.State) = V.State
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'SSN', 'SSN', 'Duplicate SSN within company - Existing PRCo: ' + CONVERT(VARCHAR(10),DUP.PRCo) + ', Employee: ' + CONVERT(VARCHAR(20),DUP.Employee)
            FROM(SELECT TOP 1 X.PRCo , X.Employee FROM dbo.bPREH X WITH (NOLOCK) JOIN dbo.bHQCO H WITH (NOLOCK) ON H.HQCo = V.PRCo WHERE	X.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),X.SSN) = V.SSN
                AND X.KeyID <> V.ExistingKeyID AND (H.DefaultCountry <> 'AU' OR V.SSN NOT IN ( '333-333-333' , '444-444-444' , '111-111-111', '000-000-000' , '987-654-321'))
		        ORDER BY X.Employee) DUP
            WHERE EXISTS
            	(
            		SELECT 1
            		FROM #ValidationUpdated U
            		WHERE	U.ImportId		= V.ImportId
            			AND U.Form			= V.Form
            			AND U.RecordSeq		= V.RecordSeq
            			AND U.ColumnName	= 'SSN'
            	)
            	AND ISNULL(V.SSN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SSN),'')

            UNION ALL
            SELECT 'Race', 'Race', 'Invalid Race Code'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'Race')
              AND ISNULL(V.Race,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Race),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRRC R WITH (NOLOCK) WHERE R.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),R.Race) = V.Race)
              
            UNION ALL
            SELECT 'PR Group', 'PRGroup', CASE WHEN V.PRGroup IS NULL THEN 'PR Group cannot be blank' ELSE 'Invalid PR Group' END
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE	U.ImportId		= V.ImportId AND U.Form			= V.Form AND U.RecordSeq		= V.RecordSeq AND U.ColumnName	= 'PRGroup')
	            AND (V.PRGroup IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.bPRGR G WITH (NOLOCK) WHERE	G.PRCo = V.PRCo AND G.PRGroup = TRY_CONVERT(INT,V.PRGroup)))

            UNION ALL
            SELECT 'PR Department', 'PRDept', 'Invalid PR Department'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'PRDept')
              AND ISNULL(V.PRDept,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PRDept),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRDP D WITH (NOLOCK) WHERE D.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),D.PRDept) = V.PRDept)

            UNION ALL
            SELECT 'Craft', 'Craft', 'Invalid Craft'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'Craft')
              AND ISNULL(V.Craft,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Craft),'')
              AND NULLIF(V.Craft,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRCM C WITH (NOLOCK) WHERE C.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),C.Craft) = V.Craft)

            UNION ALL
            SELECT 'Craft/Class', 'Class', 'Missing Craft'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('Craft','Class'))
              AND (ISNULL(V.Craft,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Craft),'') OR ISNULL(V.Class,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Class),''))
              AND NULLIF(V.Craft,'') IS NULL AND NULLIF(V.Class,'') IS NOT NULL

            UNION ALL 
            SELECT 'Craft/Class', 'Class', 'Invalid Craft/Class combination - Craft: ' + ISNULL(V.Craft,'<blank>') + ', Class: ' + ISNULL(V.Class,'<blank>')
            WHERE EXISTS(SELECT 1 FROM #ValidationUpdated U WHERE	U.ImportId		= V.ImportId AND U.Form			= V.Form AND U.RecordSeq		= V.RecordSeq AND U.ColumnName IN ('Craft','Class'))
	            AND (ISNULL(V.Craft,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Craft),'') OR ISNULL(V.Class,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Class),''))
	            AND V.Class IS NOT NULL
	            AND NOT EXISTS(SELECT 1 FROM dbo.bPRCC CC WITH (NOLOCK) WHERE	CC.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),CC.Craft) = V.Craft AND CONVERT(NVARCHAR(4000),CC.Class) = V.Class)

            UNION ALL
            SELECT 'Insurance Code', 'InsCode', 'Invalid Insurance Code'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'InsCode')
              AND ISNULL(V.InsCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.InsCode),'')
              AND NULLIF(V.InsCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQIC I WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),I.InsCode) = V.InsCode)

            UNION ALL
            SELECT 'Tax State', 'TaxState', 'Invalid Tax State'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'TaxState')
              AND ISNULL(V.TaxState,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.TaxState),'')
              AND NULLIF(V.TaxState,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.TaxState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Unemployment State', 'UnempState', 'Invalid Unemployment State'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'UnempState')
              AND ISNULL(V.UnempState,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.UnempState),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.UnempState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Insurance State', 'InsState', 'Invalid Insurance State'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'InsState')
              AND ISNULL(V.InsState,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.InsState),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.InsState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Local Code', 'LocalCode', 'Invalid Local Code'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'LocalCode')
              AND ISNULL(V.LocalCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.LocalCode),'')
              AND NULLIF(V.LocalCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRLI L WITH (NOLOCK) WHERE L.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),L.LocalCode) = V.LocalCode)

            UNION ALL
            SELECT 'Work Office Tax State', 'WOTaxState', 'Invalid Work Office Tax State'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'WOTaxState')
              AND ISNULL(V.WOTaxState,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.WOTaxState),'')
              AND NULLIF(V.WOTaxState,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK)
                              JOIN dbo.bHQST S WITH (NOLOCK) ON S.Country = H.DefaultCountry AND CONVERT(NVARCHAR(4000),S.State) = V.WOTaxState
                              WHERE H.HQCo = V.PRCo)

            UNION ALL
            SELECT 'Work Office Local Code', 'WOLocalCode', 'Invalid Work Office Local Code'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'WOLocalCode')
              AND ISNULL(V.WOLocalCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.WOLocalCode),'')
              AND NULLIF(V.WOLocalCode,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRLI L WITH (NOLOCK) WHERE L.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),L.LocalCode) = V.WOLocalCode)

            UNION ALL
            SELECT 'GL Company', 'GLCo', 'Invalid GL Company'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'GLCo')
              AND ISNULL(V.GLCo,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.GLCo),'')
              AND NULLIF(V.GLCo,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bGLCO C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.GLCo) = V.GLCo)

            UNION ALL
            SELECT 'JC Company', 'JCCo', 'Invalid JC Company'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'JCCo')
              AND ISNULL(V.JCCo,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.JCCo),'')
              AND NULLIF(V.JCCo,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bJCCO C WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),C.JCCo) = V.JCCo)

            UNION ALL
            SELECT 'Job', 'Job', 'Invalid Job'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('JCCo','Job'))
              AND (ISNULL(V.JCCo,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.JCCo),'') OR ISNULL(V.Job,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Job),''))
              AND NULLIF(V.Job,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bJCJM J WITH (NOLOCK)
                              WHERE CONVERT(NVARCHAR(4000),J.JCCo) = V.JCCo AND CONVERT(NVARCHAR(4000),J.Job) = V.Job)

            UNION ALL
            SELECT 'Crew', 'Crew', 'Invalid Crew'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'Crew')
              AND ISNULL(V.Crew,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Crew),'')
              AND NULLIF(V.Crew,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPRCR C WITH (NOLOCK) WHERE C.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),C.Crew) = V.Crew)

            UNION ALL
            SELECT 'Earnings Code', 'EarnCode', 'Invalid Earnings Code'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'EarnCode')
              AND ISNULL(V.EarnCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.EarnCode),'')
              AND NOT EXISTS (SELECT 1 FROM dbo.bPREC E WITH (NOLOCK) WHERE E.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),E.EarnCode) = V.EarnCode)

            UNION ALL
            SELECT 'OT Schedule', 'OTSched', 'Invalid OT Schedule'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'OTSched')
              AND ISNULL(V.OTSched,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.OTSched),'')
              AND NULLIF(V.OTSched,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPROT O WITH (NOLOCK) WHERE O.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),O.OTSched) = V.OTSched)

            UNION ALL
            SELECT 'Occupational Category', 'OccupCat', 'Invalid OT Schedule'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'OccupCat')
              AND ISNULL(V.OccupCat,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.OccupCat),'')
              AND NULLIF(V.OccupCat,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.bPROP O WITH (NOLOCK) WHERE O.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),O.OccupCat) = V.OccupCat)

            UNION ALL
            SELECT 'Direct Deposit', 'DirDeposit', 'Routing Transit#, Bank Acct, and Account Type are required with PreNote or Active Direct Deposits'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('DirDeposit','RoutingId','BankAcct','AcctType'))
              AND (ISNULL(V.DirDeposit,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.DirDeposit),'') OR ISNULL(V.RoutingId,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.RoutingId),'') OR ISNULL(V.BankAcct,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.BankAcct),'') OR ISNULL(V.AcctType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.AcctType),''))
              AND V.DirDeposit IN ('P','A')
              AND (NULLIF(V.RoutingId,'') IS NULL OR NULLIF(V.BankAcct,'') IS NULL OR NULLIF(V.AcctType,'') IS NULL)

            UNION ALL
            SELECT 'Direct Deposit', 'AcctType', 'Direct Deposit Account Type must be ''C'' or ''S'''
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('DirDeposit','RoutingId','BankAcct','AcctType'))
              AND V.DirDeposit IN ('P','A') AND V.AcctType NOT IN ('C','S')

            UNION ALL
            SELECT 'Email', 'Email', 'Email address is required to enable emailing of pay stubs or tax documents.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('Email','PayMethodDelivery','EmailPAYGSumYN','Email1095CYN','EmailT4YN','EmailW2YN'))
              AND ISNULL(V.Email,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Email),'')
              AND (V.PayMethodDelivery <> 'N' OR V.EmailPAYGSumYN <> 'N' OR V.Email1095CYN <> 'N' OR V.EmailT4YN <> 'N' OR V.EmailW2YN <> 'N')
              AND NULLIF(V.Email,'') IS NULL

            UNION ALL
            SELECT 'Separation Reason', 'SeparationReason', 'Separation Reason is not one of the available choices.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SeparationReason')
              AND ISNULL(V.SeparationReason,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SeparationReason),'')
              AND NULLIF(V.SeparationReason,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK) WHERE D.ComboType = 'PRSeparationReason' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.SeparationReason)

            UNION ALL
            SELECT 'CA Program Account', 'CAProgramAccount', 'Invalid CAProgramAccount'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'CAProgramAccount')
              AND ISNULL(V.CAProgramAccount,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.CAProgramAccount),'')
              AND NULLIF(V.CAProgramAccount,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vPRCAProgramAccounts A WITH (NOLOCK) WHERE A.PRCo = V.PRCo AND CONVERT(NVARCHAR(4000),A.CAProgramAccount) = V.CAProgramAccount)

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Invalid Timesheet Reviewer Group'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'TimesheetRevGroup')
              AND ISNULL(V.TimesheetRevGroup,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.TimesheetRevGroup),'')
              AND NULLIF(V.TimesheetRevGroup,'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup)

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Inactive Timesheet Reviewer Group'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'TimesheetRevGroup')
              AND ISNULL(V.TimesheetRevGroup,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.TimesheetRevGroup),'')
              AND EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup AND R.Active = 'N')

            UNION ALL
            SELECT 'Timesheet Reviewer Group', 'TimesheetRevGroup', 'Reviewer Group must be a ReviewerGroupType of Timesheet'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'TimesheetRevGroup')
              AND ISNULL(V.TimesheetRevGroup,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.TimesheetRevGroup),'')
              AND EXISTS (SELECT 1 FROM dbo.vHQRG R WITH (NOLOCK) WHERE CONVERT(NVARCHAR(4000),R.ReviewerGroup) = V.TimesheetRevGroup AND R.ReviewerGroupType <> 2)

            UNION ALL
            SELECT 'SSN Format', 'SSN', 'Invalid SSN: ' + ISNULL(V.SSN,'') + ' not in format xxx-xx-xxxx where x is a digit'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SSN')
              AND ISNULL(V.SSN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SSN),'')
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')
              AND V.SSN NOT LIKE '[0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Routing Number', 'RoutingId', 'Invalid Routing #: ' + ISNULL(V.RoutingId,'') + ' not 9 digits'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'RoutingId')
              AND ISNULL(V.RoutingId,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.RoutingId),'')
              AND NULLIF(V.RoutingId,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')
              AND V.RoutingId NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' over 17 characters'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'BankAcct')
              AND ISNULL(V.BankAcct,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.BankAcct),'')
              AND LEN(V.BankAcct) > 17
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'US')

            UNION ALL
            SELECT 'Gender Identity', 'GenderIdentityOther', 'GenderIdentityOther value required when GenderIdentity = O.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('GenderIdentity','GenderIdentityOther'))
              AND V.GenderIdentity = 'O' AND NULLIF(V.GenderIdentityOther,'') IS NULL

            UNION ALL
            SELECT 'Gender Identity', 'GenderIdentityOther', 'GenderIdentityOther should be null when GenderIdentity is not O.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('GenderIdentity','GenderIdentityOther'))
              AND V.GenderIdentity <> 'O' AND NULLIF(V.GenderIdentityOther,'') IS NOT NULL

            UNION ALL
            SELECT 'AP Vendor', 'APVendor', 'AP Vendor is already assigned to a different employee.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'APVendor')
              AND EXISTS (SELECT 1 FROM dbo.bPREH X WITH (NOLOCK)
                          WHERE CONVERT(NVARCHAR(4000),X.APVendorGroup) = V.APVendorGroup
                            AND CONVERT(NVARCHAR(4000),X.APVendor) = V.APVendor
                            AND X.Employee <> V.Employee)

            UNION ALL
            SELECT 'PAYG Email', 'EmailPAYGSumYN', 'PAYG Summary emailing is only allowed in AU Countries.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'EmailPAYGSumYN')
              AND ISNULL(V.EmailPAYGSumYN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.EmailPAYGSumYN),'')
              AND V.EmailPAYGSumYN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT '1095C Email', 'Email1095CYN', '1095C emailing is only allowed in US Countries.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'Email1095CYN')
              AND ISNULL(V.Email1095CYN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.Email1095CYN),'')
              AND V.Email1095CYN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'US')

            UNION ALL
            SELECT 'W2 Email', 'EmailW2YN', 'W2 emailing is only allowed in US Countries.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'EmailW2YN')
              AND ISNULL(V.EmailW2YN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.EmailW2YN),'')
              AND V.EmailW2YN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'US')

            UNION ALL
            SELECT 'T4 Email', 'EmailT4YN', 'T4 Slip emailing is only allowed in CA Countries.'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'EmailT4YN')
              AND ISNULL(V.EmailT4YN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.EmailT4YN),'')
              AND V.EmailT4YN = 'Y'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'CA')

            UNION ALL
            SELECT 'PAYG Income Type', 'PAYGIncomeType', 'PAYG Income Type is available only in AU Companies'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'PAYGIncomeType')
              AND ISNULL(V.PAYGIncomeType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PAYGIncomeType),'')
              AND NULLIF(V.PAYGIncomeType,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT 'PAYG Income Type', 'PAYGIncomeType', 'PAYG Income Type must be one of the following: ' + SUBSTRING((SELECT ',' + CONVERT(VARCHAR(255),DatabaseValue) FROM dbo.vDDCI WHERE ComboType = 'PRAUPAYGIncomeType' FOR XML PATH('')),2,255)
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'PAYGIncomeType')
              AND ISNULL(V.PAYGIncomeType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PAYGIncomeType),'')
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK) WHERE D.ComboType = 'PRAUPAYGIncomeType' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.PAYGIncomeType)

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Income Stream Country Code is available only in AU Companies'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'IncomeStreamCountry')
              AND ISNULL(V.IncomeStreamCountry,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.IncomeStreamCountry),'')
              AND NULLIF(V.IncomeStreamCountry,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'AU')

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Valid Income Stream Country Code is required for any Working Holiday Maker employee'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('PAYGIncomeType','IncomeStreamCountry'))
              AND (ISNULL(V.PAYGIncomeType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PAYGIncomeType),'') OR ISNULL(V.IncomeStreamCountry,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.IncomeStreamCountry),''))
              AND V.PAYGIncomeType = 'H'
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND (NOT EXISTS (SELECT 1 FROM dbo.vCountryCodesISO3166 I WITH (NOLOCK) WHERE I.Alpha2Code = V.IncomeStreamCountry)
                   OR V.IncomeStreamCountry IN ('AU','CC','CX','HM','NF'))

            UNION ALL
            SELECT 'Income Stream Country', 'IncomeStreamCountry', 'Income Stream Country Code must be null for any Salary and Wage employee'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName IN ('PAYGIncomeType','IncomeStreamCountry'))
              AND (ISNULL(V.PAYGIncomeType,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.PAYGIncomeType),'') OR ISNULL(V.IncomeStreamCountry,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.IncomeStreamCountry),''))
              AND V.PAYGIncomeType = 'S' AND NULLIF(V.IncomeStreamCountry,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')

            UNION ALL
            SELECT 'SSN Format', 'SSN', 'Invalid SSN/SIN/TFN format: ' + ISNULL(V.SSN,'')
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'SSN')
              AND ISNULL(V.SSN,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.SSN),'')
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry IN ('CA','AU'))
              AND V.SSN NOT LIKE '[0-9][0-9][0-9]-[0-9][0-9][0-9]-[0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Routing Number', 'RoutingId', 'Invalid BSB #: ' + ISNULL(V.RoutingId,'') + ' not 6 digits'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'RoutingId')
              AND ISNULL(V.RoutingId,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.RoutingId),'')
              AND NULLIF(V.RoutingId,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')
              AND V.RoutingId NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9]'

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' over 12 characters'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'BankAcct')
              AND ISNULL(V.BankAcct,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.BankAcct),'')
              AND LEN(V.BankAcct) > 12
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'CA')

            UNION ALL
            SELECT 'Bank Account', 'BankAcct', 'Invalid bank account: ' + ISNULL(V.BankAcct,'') + ' contains characters other than hyphens or alphanumerics'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'BankAcct')
              AND ISNULL(V.BankAcct,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.BankAcct),'')
              AND PATINDEX('%[^0-9a-zA-Z-]%',V.BankAcct) <> 0
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'AU')

            UNION ALL
            SELECT 'T4 Dental Benefits', 'DentalBenefitsCode', 'Dental Benefits Code (T4) is available only in CA Companies'
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'DentalBenefitsCode')
              AND ISNULL(V.DentalBenefitsCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.DentalBenefitsCode),'')
              AND NULLIF(V.DentalBenefitsCode,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry <> 'CA')

            UNION ALL
            SELECT 'T4 Dental Benefits', 'DentalBenefitsCode', 'Dental Benefits Code (T4) must be either null or one of the following: ' + SUBSTRING((SELECT ', ' + CONVERT(VARCHAR(255),DatabaseValue) FROM dbo.vDDCI WHERE ComboType = 'PRT4DentalBenefits' FOR XML PATH('')),3,255)
            WHERE EXISTS (SELECT 1 FROM #ValidationUpdated U WHERE U.ImportId = V.ImportId AND U.Form = V.Form AND U.RecordSeq = V.RecordSeq AND U.ColumnName = 'DentalBenefitsCode')
              AND ISNULL(V.DentalBenefitsCode,'') <> ISNULL(CONVERT(NVARCHAR(4000),P.DentalBenefitsCode),'')
              AND NULLIF(V.DentalBenefitsCode,'') IS NOT NULL
              AND EXISTS (SELECT 1 FROM dbo.bHQCO H WITH (NOLOCK) WHERE H.HQCo = V.PRCo AND H.DefaultCountry = 'CA')
              AND NOT EXISTS (SELECT 1 FROM dbo.vDDCI D WITH (NOLOCK) WHERE D.ComboType = 'PRT4DentalBenefits' AND CONVERT(NVARCHAR(4000),D.DatabaseValue) = V.DentalBenefitsCode)
        ) E (Validation, ColumnName, ErrorMessage)
    WHERE V.ActionType = 'UPDATE';


    /**************************************************************************
    * Remove Duplicate Validation Messages                                  *
    **************************************************************************/
    ;WITH Dups AS
    (
        SELECT  RowNum = ROW_NUMBER() OVER
                    (PARTITION BY ImportId, Form, RecordSeq, PRCo, Employee, ActionType, ErrorMessage
                     ORDER BY Validation, ColumnName)
        FROM #ValidationErrors
    )
    DELETE FROM Dups
    WHERE RowNum > 1;


/**************************************************************************
*	Return Crystal Report Results										  *
**************************************************************************/
		IF OBJECT_ID('tempdb..#Final') IS NOT NULL
			DROP TABLE #Final;

		CREATE TABLE #Final
			( ImportId				VARCHAR(100)
			, ImportTemplate		VARCHAR(100)
			, ImportTemplateDesc	VARCHAR(100)
			, Form					VARCHAR(100)
			, FormTitle				VARCHAR(100)
			, RecordSeq				INT
			, PRCo					INT
			, Employee				INT
			, EmployeeName			VARCHAR(100)
			, Identifier			INT
			, ColumnName			VARCHAR(100)
			, ColumnDesc			VARCHAR(100)
			, OldValue				NVARCHAR(MAX)
			, NewValue				NVARCHAR(MAX)
			, ErrorMsg				NVARCHAR(MAX)
			, ChangedFieldYN		CHAR(1)
			, RecordType			CHAR(1)
            , NewEmployeeYN         CHAR(1)
			, RowNum				INT IDENTITY(1,1));

	INSERT INTO #Final
		( ImportId, ImportTemplate, ImportTemplateDesc, Form, FormTitle, RecordSeq, PRCo, Employee, EmployeeName, Identifier, ColumnName, ColumnDesc, OldValue, NewValue
		, ErrorMsg, ChangedFieldYN, RecordType, NewEmployeeYN)

	SELECT DISTINCT
		  ImportId				= A.ImportId
		, ImportTemplate		= A.ImportTemplate
		, ImportTemplateDesc	= IMTH.Description
		, Form					= A.Form
		, FormTitle				= DDFH.Title
		, RecordSeq				= A.RecordSeq			
		, PRCo					= A.PRCo				
		, Employee				= A.Employee
		, EmployeeName			= CASE WHEN A.NewEmployeeYN = 'Y' THEN ISNULL(IMWEName.EmployeeName, 'New Employee') ELSE PREHFullName.FullName END
		, Identifier			= A.Identifier		
		, ColumnName			= A.ColumnName	
		, ColumnDesc			= A.ColumnDesc
		, OldValue				= A.OldValue			
		, NewValue				= A.NewValue
		, ErrorMsg				= NULL
		, ChangedFieldYN		= A.ChangedFieldYN	
		, RecordType			= 'H'
        , NewEmployeeYN         = A.NewEmployeeYN
	FROM #Results A
		LEFT JOIN DDFHShared DDFH
			ON	A.Form	= DDFH.Form
		LEFT JOIN IMTH IMTH
			ON	A.ImportTemplate	= IMTH.ImportTemplate
		LEFT JOIN PREHFullName
			ON	A.PRCo				= PREHFullName.PRCo
			AND A.Employee			= PREHFullName.Employee
        OUTER APPLY(SELECT EmployeeName = MAX(CASE WHEN IMWE.ColumnName = 'LastName'  THEN IMWE.UploadVal END) + ', ' + MAX(CASE WHEN IMWE.ColumnName = 'FirstName' THEN IMWE.UploadVal END)
		            FROM #IMWE IMWE
		            WHERE	IMWE.ImportId			= A.ImportId
		            	AND IMWE.ImportTemplate	= A.ImportTemplate
		            	AND IMWE.Form				= A.Form
		            	AND IMWE.RecordSeq			= A.RecordSeq) IMWEName
	WHERE A.Identifier = 0

	INSERT INTO #Final
		( ImportId, ImportTemplate, ImportTemplateDesc, Form, FormTitle, RecordSeq, PRCo, Employee, EmployeeName, Identifier, ColumnName, ColumnDesc, OldValue, NewValue
		, ErrorMsg, ChangedFieldYN, RecordType, NewEmployeeYN)	
	
	SELECT	  ImportId				= A.ImportId
			, ImportTemplate		= A.ImportTemplate
			, ImportTemplateDesc	= IMTH.Description
			, Form					= A.Form
			, FormTitle				= DDFH.Title
			, RecordSeq				= A.RecordSeq			
			, PRCo					= A.PRCo				
			, Employee				= A.Employee
            , EmployeeName			= CASE WHEN A.NewEmployeeYN = 'Y' THEN ISNULL(IMWEName.EmployeeName, 'New Employee') ELSE PREHFullName.FullName END
			, Identifier			= A.Identifier		
			, ColumnName			= A.ColumnName	
			, ColumnDesc			= A.ColumnDesc
			, OldValue				= A.OldValue			
			, NewValue				= A.NewValue
			, ErrorMsg				= ERR.ErrorMsg
			, ChangedFieldYN		= A.ChangedFieldYN	
			, RecordType			= 'D'
            , NewEmployeeYN         = A.NewEmployeeYN
	FROM #Results A
		LEFT JOIN DDFHShared DDFH
			ON	A.Form	= DDFH.Form
		LEFT JOIN IMTH IMTH
			ON	A.ImportTemplate	= IMTH.ImportTemplate
		LEFT JOIN PREHFullName
			ON	A.PRCo				= PREHFullName.PRCo
			AND A.Employee			= PREHFullName.Employee
		OUTER APPLY
			(
				SELECT ErrorMsg = STUFF
					((SELECT '; ' + E.ErrorMessage
					  FROM #ValidationErrors E
					  WHERE	E.ImportId		= A.ImportId
						AND E.ImportTemplate	= A.ImportTemplate
						AND E.Form			= A.Form
						AND E.RecordSeq		= A.RecordSeq
						AND E.PRCo			= A.PRCo
						AND E.Employee		= A.Employee
						AND E.ColumnName		= A.ColumnName
					  ORDER BY E.Validation, E.ErrorMessage
					  FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 2, '')
			) ERR
        OUTER APPLY(SELECT EmployeeName = MAX(CASE WHEN IMWE.ColumnName = 'LastName'  THEN IMWE.UploadVal END) + ', ' + MAX(CASE WHEN IMWE.ColumnName = 'FirstName' THEN IMWE.UploadVal END)
		            FROM #IMWE IMWE
		            WHERE	IMWE.ImportId			= A.ImportId
		            	AND IMWE.ImportTemplate	= A.ImportTemplate
		            	AND IMWE.Form				= A.Form
		            	AND IMWE.RecordSeq			= A.RecordSeq) IMWEName
	WHERE A.Identifier <> 0

	SELECT *
	FROM #Final
    WHERE	PRCo		= ISNULL(@PRCo, PRCo)
    	AND Employee	= ISNULL(@Employee, Employee)
    	AND (@ChangesOnlyYN = 'N' OR ChangedFieldYN = 'Y')
    	AND (@ErrorsOnlyYN = 'N' OR ISNULL(ErrorMsg,'') <> '')
	ORDER BY PRCo, Employee, CASE RecordType WHEN 'H' THEN 1 ELSE 2 END, Identifier

		--SELECT MAX(DATALENGTH(ColumnDesc)) FROM #Results

END
GO

EXEC dbo.cspBIG_ADPEmployeeImportCompare
	  @ImportId			= 'ADPEMPLTEST'
	, @PRCo				= NULL--1
	, @Employee			= NULL--31238
	, @ChangesOnlyYN	= 'N'
    , @ErrorsOnlyYN     = 'Y'