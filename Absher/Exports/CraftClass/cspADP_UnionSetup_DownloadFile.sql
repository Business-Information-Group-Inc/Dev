CREATE OR ALTER PROCEDURE dbo.cspADP_UnionSetup_DownloadFile
	( @PRCo					INT			= 0
	, @FileType				VARCHAR(100)
	, @ReturnMessage		VARCHAR(4000) OUTPUT)
AS
/******************************************************************************
Project:	Absher - ADP Union Setup Export
Author:		Jake Fisher, Business Information Group

Purpose:	ADP file creation wrapper for Vista custom buttons.
			Builds local-download versions of the ADP Union Setup Files.
							
Change Log:

	20260708	JF	Initial Development
******************************************************************************/
BEGIN TRY

	SET NOCOUNT ON;

	/**************************************************************************
	*	Setup Variables & Temp Objects										  *
	**************************************************************************/
		DECLARE	  @ReturnValue			INT				= 0  
				, @ErrSeverity			INT				= 0
				, @ErrState				INT				= 0
				, @ErrMsg				VARCHAR(MAX)	= ''
		
		DECLARE	  @CRLF					CHAR(2)			= CHAR(13) + CHAR(10)
				, @UnionBenFrngContent	VARCHAR(MAX)	= ''
				, @UnionRatesContent	VARCHAR(MAX)	= ''
				, @FilesGenerated		INT				= 0
				, @UnionBenFrngFileType	VARCHAR(260)	= 'UnionBenefitsFringes'
				, @UnionRatesFileType	VARCHAR(260)	= 'UnionRates'
				, @InitialPath			VARCHAR(260)	= NULL
				, @UnionBenFrngFileName	VARCHAR(260)	= NULL
				, @UnionRatesFileName	VARCHAR(260)	= NULL
				, @FileExtension		VARCHAR(10)		= 'csv'

		
		DECLARE	@Results TABLE
			( Sort						INT IDENTITY(1, 1)	PRIMARY KEY
			, FilePath					VARCHAR(260)
			, FileContent				VARCHAR(MAX)
			, FileAppend				CHAR(1)
			, InitialPath				VARCHAR(260)
			, DefaultFileExtension		VARCHAR(10)
			, IsError					CHAR(1)				NULL
			, IsSkip					CHAR(1)				NULL
			, Message					VARCHAR(4000)		NULL);

	/**************************************************************************
	*	Build Detail Data											  		  *
	**************************************************************************/
	-- Union Fringe Benefits
		SET @UnionBenFrngContent	= '';
		SET @UnionRatesContent		= '';

		EXEC dbo.cspADP_UnionSetup_MakeFile;

		DECLARE	@UnionBenFrngContentTable TABLE
			( [Data]				VARCHAR(MAX)
			, SortOrder				INT
			, RecOrder				INT)

		INSERT INTO @UnionBenFrngContentTable
			([Data], SortOrder, RecOrder)

			SELECT	  [Data]				= CAST('Union Code, Class Code, Class Description, Effective Date, Benefit Name, Rate Amt, Rate Type, Applied To, Paid Hours, Memo, Deduction, Earnings, Reduces Cash Fringes' AS VARCHAR(MAX))
					, SortOrder				= 0
					, RecOrder				= 0
			
			UNION ALL

			SELECT    [Data]        = '"' + COALESCE(CAST(UnionCode AS VARCHAR(MAX)),'')		+ '",' 
						            + '"' + COALESCE(CAST(ClassCode AS VARCHAR(MAX)),'')		+ '",' 
									+ '"' + COALESCE(CAST(ClassCodeDesc AS VARCHAR(MAX)),'')	+ '",'  
									+ '"' + COALESCE(CAST(EffectiveDate AS VARCHAR(MAX)),'')	+ '",'  
									+ '"' + COALESCE(CAST(BenefitName AS VARCHAR(MAX)),'')		+ '",'  
									+ '"' + COALESCE(CAST(RateAmt AS VARCHAR(MAX)),'')			+ '",' 
									+ '"' + COALESCE(CAST(RateType AS VARCHAR(MAX)),'')			+ '",'  
									+ '"' + COALESCE(CAST(AppliedTo AS VARCHAR(MAX)),'')		+ '",'  
									+ '"' + COALESCE(CAST(PaidHours AS VARCHAR(MAX)),'')		+ '",'  
									+ '"' + COALESCE(CAST(Memo AS VARCHAR(MAX)),'')				+ '",'  
									+ '"' + COALESCE(CAST(Deduction AS VARCHAR(MAX)),'')		+ '",'  
									+ '"' + COALESCE(CAST(Earnings AS VARCHAR(MAX)),'')			+ '",'  
									+ '"' + COALESCE(CAST(ReduceCashFringe AS VARCHAR(MAX)),'')	+ '"' 
					, SortOrder				= 1
					, RecOrder				= ROW_NUMBER() OVER(ORDER BY UnionCode, ClassCode, BenefitName)
			FROM dbo.ctADPUnionFringBenefits

		SELECT @UnionBenFrngContent = STUFF((	SELECT @CRLF + COALESCE(src.[Data], '') 
												FROM @UnionBenFrngContentTable src ORDER BY src.SortOrder, src.RecOrder FOR XML PATH(''), TYPE ).value('.', 'VARCHAR(MAX)'), 1, LEN(@CRLF), '');
		

		DECLARE	@UnionRatesContentTable TABLE
			( [Data]				VARCHAR(MAX)
			, SortOrder				INT
			, RecOrder				INT)
			
		INSERT INTO @UnionRatesContentTable
			([Data], SortOrder, RecOrder)

		SELECT	  [Data]				= 'Union Code, Class Code, Class Description, Effective Date, Union Rate, Shift 2, Shift 3'
				, SortOrder				= 0
				, RecOrder				= 0
		
		UNION ALL

		SELECT    [Data]				= '"' + COALESCE(CAST(UnionCode AS VARCHAR(MAX)),'')		+ '",'  
										+ '"' + COALESCE(CAST(ClassCode AS VARCHAR(MAX)),'')		+ '",' 
										+ '"' + COALESCE(CAST(ClassDesc AS VARCHAR(MAX)),'')		+ '",'
										+ '"' + COALESCE(CAST(EffectiveDate AS VARCHAR(MAX)),'')	+ '",' 
										+ '"' + COALESCE(CAST(UnionRate AS VARCHAR(MAX)),'')		+ '",' 
										+ '"' + COALESCE(CAST(Shift2 AS VARCHAR(MAX)),'')			+ '",' 
										+ '"' + COALESCE(CAST(Shift3 AS VARCHAR(MAX)),'')			+ '"' 
		        , SortOrder				= 1
		        , RecOrder				= ROW_NUMBER() OVER(ORDER BY UnionCode, ClassCode)
		FROM dbo.ctADPUnionRates

		SELECT @UnionRatesContent	  = STUFF((	SELECT @CRLF + COALESCE(src.[Data], '') 
												FROM @UnionRatesContentTable src 
												ORDER BY src.SortOrder, src.RecOrder FOR XML PATH(''), TYPE ).value('.', 'VARCHAR(MAX)'), 1, LEN(@CRLF), '');

	IF @FileType = 'UnionBenefitsFringes'
		BEGIN
			IF COALESCE(@UnionBenFrngContent, '') <> ''
				BEGIN

					INSERT INTO @Results 
						( FilePath,FileContent, FileAppend, InitialPath, DefaultFileExtension, Message)
					
					SELECT	  FilePath				= 'prompt'
							, FileContent			= @UnionBenFrngContent
							, FileAppend			= 'N'
							, InitialPath			= ''
							, DefaultFileExtension	= ''
							, Message				= 'ADP Union Setups - Union Benefit Fringes generated successfully.'
					
					SELECT	@FilesGenerated += 1;
				
				END

		IF @FilesGenerated = 0
			BEGIN

				SELECT	  @ReturnMessage	= 'No file data was generated.' + CHAR(10)
						, @ReturnValue		= 1;

				INSERT	INTO @Results 
					( FilePath, FileContent, FileAppend, InitialPath, DefaultFileExtension, IsError, Message)
			
				SELECT	  FilePath				= ''
						, FileContent			= ''
						, FileAppend			= 'N'
						, InitialPath			= ''
						, DefaultFileExtension	= ''
						, IsError				= 'Y'
						, Message				= @ReturnMessage;

				SELECT	  FilePath
						, FileContent
						, FileAppend
						, InitialPath
						, DefaultFileExtension
						, IsError
						, IsSkip
						, Message
				FROM	@Results
				ORDER BY Sort;

				RETURN	@ReturnValue;
		
			END

		SELECT	  @ReturnMessage = ''+CAST(@FilesGenerated AS VARCHAR)+' file'+CASE WHEN @FilesGenerated = 2 THEN 's' ELSE '' END +' prepared and saved.'
				, @ReturnValue = 0;

		GOTO sp_end
		END; 

	IF @FileType = 'UnionRates'
		BEGIN

			IF COALESCE(@UnionRatesContent, '') <> ''
				BEGIN
					INSERT INTO @Results
						( FilePath, FileContent, FileAppend, InitialPath, DefaultFileExtension, Message)

					SELECT	  FilePath				= 'prompt'
							, FileContent			= @UnionRatesContent
							, FileAppend			= 'N'
							, InitialPath			= ''
							, DefaultFileExtension	= ''
							, Message				= 'ADP Union Setups - Union Rates generated successfully.'
				
					SELECT	@FilesGenerated += 1;
				
				END

			IF @FilesGenerated = 0
				BEGIN

					SELECT	  @ReturnMessage	= 'No file data was generated.' + CHAR(10)
							, @ReturnValue		= 1;

					INSERT	INTO @Results 
						( FilePath, FileContent, FileAppend, InitialPath, DefaultFileExtension, IsError, Message)
				
					SELECT	  FilePath				= ''
							, FileContent			= ''
							, FileAppend			= 'N'
							, InitialPath			= ''
							, DefaultFileExtension	= ''
							, IsError				= 'Y'
							, Message				= @ReturnMessage;

					SELECT	  FilePath
							, FileContent
							, FileAppend
							, InitialPath
							, DefaultFileExtension
							, IsError
							, IsSkip
							, Message
					FROM	@Results
					ORDER BY Sort;

					RETURN	@ReturnValue;
			
				END

			SELECT	  @ReturnMessage = ''+CAST(@FilesGenerated AS VARCHAR)+' file'+CASE WHEN @FilesGenerated = 2 THEN 's' ELSE '' END +' prepared and saved.'
					, @ReturnValue = 0;
		
		GOTO sp_end
		
		END 

sp_end:

/**************************************************************************
*	Cleanup and Misc.													  *
**************************************************************************/
	SELECT	  FilePath
			, FileContent
			, FileAppend
			, InitialPath
			, DefaultFileExtension
			, IsError
			, IsSkip
			, Message
	FROM @Results 
	ORDER BY Sort;

	RETURN	@ReturnValue;

END TRY

BEGIN CATCH
	SELECT	@ErrSeverity	= ERROR_SEVERITY(),
			@ErrState		= ERROR_STATE(),
			@ErrMsg			= ERROR_MESSAGE()
	RAISERROR (@ErrMsg, @ErrSeverity, @ErrState);
END CATCH;
GO

GRANT EXECUTE ON cspADP_UnionSetup_DownloadFile TO [public];
GRANT EXECUTE ON cspADP_UnionSetup_DownloadFile TO [VCSUsers];

GO

DECLARE	@ReturnMessage VARCHAR(4000)

EXEC [dbo].[cspADP_UnionSetup_DownloadFile]
	 @FileType				= 'UnionRates'
	, @ReturnMessage		= @ReturnMessage OUTPUT

SELECT	@ReturnMessage as N'@ReturnMessage'


GO
