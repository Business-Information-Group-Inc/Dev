USE [Viewpoint]
GO
SET ANSI_NULLS OFF
GO
SET QUOTED_IDENTIFIER OFF
GO

CREATE OR ALTER PROCEDURE [dbo].cspBIG_IMDefaultsADPGLJE
/***********************************************************
 * CREATED BY:		BIG Jake Fisher	
 *
 * Usage:			Custom User Routine to update Upload Values to import into ADP GL Journal Enty.
 *
 * Input params:	@Company		Current Company
 *					@ImportId	   	Import Identifier
 *					@ImportTemplate	Import ImportTemplate
 *					@Form  			Imporrt Form
 *
 * Output params:	@msg		error message
 *
 * Return code:		0 = success
 *				  , 1 = failure
 ************************************************************/
	( @Company			bCompany
	, @ImportId			VARCHAR(20)
	, @ImportTemplate	VARCHAR(20)
	, @Form				VARCHAR(20)
	, @msg				VARCHAR(120) OUTPUT)

AS

SET NOCOUNT ON

	DECLARE	  @rcode		INT				= 0
			, @Desc			VARCHAR(120)	= ''
			, @RecType		VARCHAR(100)	= ''
			, @Recseq		INT				= 0
			, @Uploadval	VARCHAR(20)		= ''

	SELECT @RecType	= RecordType
	FROM Viewpoint.dbo.IMTR
	WHERE	ImportTemplate	= @ImportTemplate
		AND Form			= @Form

	DECLARE @IMWE_UPDATE TABLE
		( ImportId			VARCHAR(100)
		, ImportTemplate	VARCHAR(100)
		, Form				VARCHAR(100)
		, Identifier		VARCHAR(100)
		, ColumnName		VARCHAR(100)
		, RecordSeq			INT
		, ImportedVal		VARCHAR(100)
		, UploadVal			VARCHAR(100))

	INSERT @IMWE_UPDATE
		(ImportId, ImportTemplate, Form, Identifier, ColumnName, RecordSeq, ImportedVal, UploadVal)

	SELECT	  ImportId			= IMWE.ImportId
			, ImportTemplate	= IMWE.ImportTemplate
			, Form				= IMWE.Form
			, Identifier		= IMWE.Identifier
			, ColumnName		= DDUD.ColumnName
			, RecordSeq			= IMWE.RecordSeq
			, ImportedVal		= IMWE.ImportedVal
			, UploadVal			= IMWE.UploadVal
	FROM Viewpoint.dbo.IMWE
		JOIN Viewpoint.dbo.IMTD 
			ON	IMWE.ImportTemplate	= IMTD.ImportTemplate
			AND IMWE.Identifier		= IMTD.Identifier
		JOIN Viewpoint.dbo.DDUD 
			ON	IMWE.Form			= DDUD.Form
			AND IMWE.Identifier		= DDUD.Identifier
	WHERE	IMWE.ImportId		= @ImportId 
		AND IMWE.ImportTemplate	= @ImportTemplate 
		AND IMWE.Form			= @Form
	ORDER BY  IMWE.ImportId
			, IMWE.ImportTemplate
			, IMWE.Identifier
			, IMWE.RecordSeq

	--SELECT * FROM @IMWE_UPDATE

	DECLARE	  @MinRecSeq	INT	= 0
			, @MaxRecSeq	INT	= 0

	SELECT	  @MinRecSeq	= MIN(RecordSeq) 
			, @MaxRecSeq	= MAX(RecordSeq)
	FROM @IMWE_UPDATE

	WHILE @MinRecSeq <= @MaxRecSeq
		BEGIN
		-- Mth
			UPDATE IMWE SET UploadVal	= CASE WHEN ISNULL(IMWE.ImportedVal,'') = '' THEN CAST(MONTH(GETDATE()) AS VARCHAR)+'/'+CAST(YEAR(GETDATE()) AS VARCHAR)
										  ELSE CAST(IMWE.ImportedVal AS VARCHAR) + '/01/' + CAST(YEAR(GETDATE()) AS VARCHAR) END
			FROM Viewpoint.dbo.bIMWE IMWE
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @RecType
				AND IMWE.RecordSeq		= @MinRecSeq
				AND IMWE.Identifier		= 5			-- Mth

		-- Amount
			UPDATE IMWE SET UploadVal	= TRY_CONVERT(DECIMAL(18,2), REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(IMWE.ImportedVal, '$', ''), ',', ''), '(', '-'), ')', ''),'"','')) 
			FROM Viewpoint.dbo.bIMWE IMWE
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @RecType
				AND IMWE.RecordSeq		= @MinRecSeq
				AND IMWE.Identifier		= 55			-- Amount

			SELECT @MinRecSeq = @MinRecSeq + 1

		END

bspexit:
	IF @rcode	= 0
		BEGIN
			SELECT @msg = CHAR(10) + ISNULL(@Desc,'') + CHAR(13) + CHAR(13) + @ImportTemplate
		END
	ELSE
		BEGIN
			SELECT @msg	= CHAR(10) + ISNULL(@Desc,'ERRORS EXIST!') + CHAR(13) + CHAR(13) + @ImportTemplate
		END

RETURN @rcode

GO

GRANT EXECUTE ON OBJECT::dbo.cspBIG_IMDefaultsADPGLJE TO VCSUsers
