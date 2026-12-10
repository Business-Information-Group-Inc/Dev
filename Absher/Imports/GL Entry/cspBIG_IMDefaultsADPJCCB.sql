USE [Viewpoint]
GO
SET ANSI_NULLS OFF
GO
SET QUOTED_IDENTIFIER OFF
GO

CREATE OR ALTER PROCEDURE [dbo].cspBIG_IMDefaultsADPJCCB
/***********************************************************
 * CREATED BY:		BIG Jake Fisher	
 *
 * Usage:			Custom User Routine to update Upload Values to import into ADP JC Cost Adjustment Journal Enty.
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
		-- GLCo
			UPDATE IMWE SET UploadVal	= JCCO.GLCo
			FROM Viewpoint.dbo.bIMWE IMWE
				JOIN Viewpoint.dbo.bIMWE IMWE_JCCO
					ON	IMWE.ImportId			= IMWE_JCCO.ImportId		
					AND IMWE.ImportTemplate		= IMWE_JCCO.ImportTemplate	 
					AND IMWE.Form				= IMWE_JCCO.Form			
					AND IMWE.RecordType			= IMWE_JCCO.RecordType		
					AND IMWE.RecordSeq			= IMWE_JCCO.RecordSeq		
					AND IMWE_JCCO.Identifier	= 0			-- JCCO	
				JOIN bJCCO JCCO
					ON	IMWE_JCCO.UploadVal	= JCCO.JCCo
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @RecType
				AND IMWE.RecordSeq		= @MinRecSeq
				AND IMWE.Identifier		= 30			-- GLCo

		-- PRCo
			UPDATE IMWE SET UploadVal	= JCCO.PRCo
			FROM Viewpoint.dbo.bIMWE IMWE
				JOIN Viewpoint.dbo.bIMWE IMWE_JCCO
					ON	IMWE.ImportId			= IMWE_JCCO.ImportId		
					AND IMWE.ImportTemplate		= IMWE_JCCO.ImportTemplate	 
					AND IMWE.Form				= IMWE_JCCO.Form			
					AND IMWE.RecordType			= IMWE_JCCO.RecordType		
					AND IMWE.RecordSeq			= IMWE_JCCO.RecordSeq		
					AND IMWE_JCCO.Identifier	= 0			-- JCCO	
				JOIN bJCCO JCCO
					ON	IMWE_JCCO.UploadVal	= JCCO.JCCo
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @RecType
				AND IMWE.RecordSeq		= @MinRecSeq
				AND IMWE.Identifier		= 120			-- GLCo
			
		-- Phase
			UPDATE IMWE SET UploadVal	= Viewpoint.dbo.bfMuliPartFormat(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(IMWE.ImportedVal, '.', ''), '-', ''), CHAR(13), ''), CHAR(10), ''), CHAR(9), ''), DDDT.InputMask)
			FROM Viewpoint.dbo.bIMWE IMWE
				JOIN Viewpoint.dbo.vDDDTc DDDT
					ON	DDDT.Datatype = 'bPhase'
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @RecType
				AND IMWE.RecordSeq		= @MinRecSeq
				AND IMWE.Identifier		= 60			-- Phase

		-- Cost
			UPDATE IMWE SET UploadVal	= IMWE_HRS.UploadVal * CASE WHEN IMWE_D.UploadVal < JCRT.EffectiveDate THEN JCRD.OldRate ELSE JCRD.NewRate END
			--SELECT	  IMWE.ImportId, IMWE.ImportTemplate, IMWE.Form, IMWE.Seq, IMWE.Identifier, IMWE.RecordSeq, IMWE.ImportedVal, JCCo = IMWE_JCCO.UploadVal, Job = IMWE_JOB.UploadVal
			--		, RateTemplate = JCJM.RateTemplate, Craft = IMWE_CR.UploadVal, Class = IMWE_CC.UploadVal, Hours	= IMWE_HRS.UploadVal
			--		, Cost = IMWE_HRS.UploadVal * CASE WHEN IMWE_D.UploadVal < JCRT.EffectiveDate THEN JCRD.OldRate ELSE JCRD.NewRate END
			FROM Viewpoint.dbo.bIMWE IMWE
				JOIN Viewpoint.dbo.bIMWE IMWE_JCCO
					ON	IMWE.ImportId			= IMWE_JCCO.ImportId		
					AND IMWE.ImportTemplate		= IMWE_JCCO.ImportTemplate	 
					AND IMWE.Form				= IMWE_JCCO.Form			
					AND IMWE.RecordType			= IMWE_JCCO.RecordType		
					AND IMWE.RecordSeq			= IMWE_JCCO.RecordSeq		
					AND IMWE_JCCO.Identifier	= 0			-- JCCO	
				JOIN Viewpoint.dbo.bIMWE IMWE_JOB
					ON	IMWE.ImportId			= IMWE_JOB.ImportId		
					AND IMWE.ImportTemplate		= IMWE_JOB.ImportTemplate	 
					AND IMWE.Form				= IMWE_JOB.Form			
					AND IMWE.RecordType			= IMWE_JOB.RecordType		
					AND IMWE.RecordSeq			= IMWE_JOB.RecordSeq		
					AND IMWE_JOB.Identifier		= 55			-- Job
				JOIN Viewpoint.dbo.bIMWE IMWE_CR
					ON	IMWE.ImportId			= IMWE_CR.ImportId		
					AND IMWE.ImportTemplate		= IMWE_CR.ImportTemplate	 
					AND IMWE.Form				= IMWE_CR.Form			
					AND IMWE.RecordType			= IMWE_CR.RecordType		
					AND IMWE.RecordSeq			= IMWE_CR.RecordSeq		
					AND IMWE_CR.Identifier		= 125			-- Craft
				JOIN Viewpoint.dbo.bIMWE IMWE_CC
					ON	IMWE.ImportId			= IMWE_CC.ImportId		
					AND IMWE.ImportTemplate		= IMWE_CC.ImportTemplate	 
					AND IMWE.Form				= IMWE_CC.Form			
					AND IMWE.RecordType			= IMWE_CC.RecordType		
					AND IMWE.RecordSeq			= IMWE_CC.RecordSeq		
					AND IMWE_CC.Identifier		= 130			-- Class
				JOIN Viewpoint.dbo.bIMWE IMWE_D
					ON	IMWE.ImportId			= IMWE_D.ImportId		
					AND IMWE.ImportTemplate		= IMWE_D.ImportTemplate	 
					AND IMWE.Form				= IMWE_D.Form			
					AND IMWE.RecordType			= IMWE_D.RecordType		
					AND IMWE.RecordSeq			= IMWE_D.RecordSeq		
					AND IMWE_D.Identifier		= 75			-- Actual Date
				JOIN Viewpoint.dbo.bIMWE IMWE_HRS
					ON	IMWE.ImportId			= IMWE_HRS.ImportId		
					AND IMWE.ImportTemplate		= IMWE_HRS.ImportTemplate	 
					AND IMWE.Form				= IMWE_HRS.Form			
					AND IMWE.RecordType			= IMWE_HRS.RecordType		
					AND IMWE.RecordSeq			= IMWE_HRS.RecordSeq		
					AND IMWE_HRS.Identifier		= 95			-- Hours
				LEFT JOIN bJCJM JCJM
					ON	IMWE_JCCO.UploadVal		= JCJM.JCCo
					AND IMWE_JOB.UploadVal		= JCJM.Job
				LEFT JOIN bJCRT JCRT
					ON	JCJM.JCCo				= JCRT.JCCo
					AND JCJM.RateTemplate		= JCRT.RateTemplate
				LEFT JOIN bJCRD JCRD
					ON	JCJM.JCCo				= JCRD.JCCo
					AND JCJM.RateTemplate		= JCRD.RateTemplate
					AND IMWE_CR.UploadVal		= JCRD.Craft
					AND IMWE_CC.UploadVal		= JCRD.Class
					AND ISNULL(JCRD.EarnFactor,1)	< 1.5
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @RecType
				AND IMWE.RecordSeq		= @MinRecSeq
				AND IMWE.Identifier		= 105			-- Cost

		-- JCFixedRateGLAcct
			UPDATE IMWE SET UploadVal	= PRDP.JCFixedRateGLAcct
			--SELECT	  IMWE.ImportId, IMWE.ImportTemplate, IMWE.Form, IMWE.Seq, IMWE.Identifier, IMWE.RecordSeq, IMWE.ImportedVal, IMWE.UploadVal, PREH.PRDept, PRDP.JCFixedRateGLAcct
			FROM Viewpoint.dbo.bIMWE IMWE
				JOIN Viewpoint.dbo.bIMWE IMWE_PRCO
					ON	IMWE.ImportId			= IMWE_PRCO.ImportId		
					AND IMWE.ImportTemplate		= IMWE_PRCO.ImportTemplate	 
					AND IMWE.Form				= IMWE_PRCO.Form			
					AND IMWE.RecordType			= IMWE_PRCO.RecordType		
					AND IMWE.RecordSeq			= IMWE_PRCO.RecordSeq		
					AND IMWE_PRCO.Identifier	= 120			-- JCCO
				JOIN Viewpoint.dbo.bIMWE IMWE_PREH
					ON	IMWE.ImportId			= IMWE_PREH.ImportId		
					AND IMWE.ImportTemplate		= IMWE_PREH.ImportTemplate	 
					AND IMWE.Form				= IMWE_PREH.Form			
					AND IMWE.RecordType			= IMWE_PREH.RecordType		
					AND IMWE.RecordSeq			= IMWE_PREH.RecordSeq		
					AND IMWE_PREH.Identifier	= 270			-- Employee
				LEFT JOIN bPREH PREH
					ON	IMWE_PRCO.UploadVal		= PREH.PRCo
					AND IMWE_PREH.UploadVal		= PREH.Employee
				LEFT JOIN bPRDP PRDP
					ON	PREH.PRCo				= PRDP.PRCo
					AND PREH.PRDept				= PRDP.PRDept
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @RecType
				AND IMWE.RecordSeq		= @MinRecSeq
				AND IMWE.Identifier		= 90			-- GLOffsetAcct

		-- EarnFactor
			UPDATE IMWE SET UploadVal	= 1
			FROM Viewpoint.dbo.bIMWE IMWE
			WHERE	IMWE.ImportId		= @ImportId 
				AND IMWE.ImportTemplate	= @ImportTemplate 
				AND IMWE.Form			= @Form
				AND IMWE.RecordType		= @RecType
				AND IMWE.RecordSeq		= @MinRecSeq
				AND IMWE.Identifier		= 140			-- EarnFactor

/*
	-- Errors
			-- Employee
				SELECT 1
				FROM Viewpoint.dbo.IMWE A
					JOIN Viewpoint.dbo.bPREH PREH
						ON	PREH.PRCo		= @PRCompany
						AND A.UploadVal		= B.LeaveCode
				WHERE	A.ImportId			= @ImportId
					AND A.ImportTemplate	= @ImportTemplate
					AND A.Form				= @Form
					AND A.Identifier		= 15
					AND A.RecordSeq			= @MinRecSeq

					IF @@ROWCOUNT = 0
						BEGIN
							-- Write back to IMWE
								UPDATE IMWE SET UploadVal	= NULL
								FROM Viewpoint.dbo.bIMWE IMWE
								WHERE	IMWE.ImportId		= @ImportId 
									AND IMWE.ImportTemplate	= @ImportTemplate 
									AND IMWE.Form			= @Form
									AND IMWE.RecordType		= @RecType
									AND IMWE.RecordSeq		= @MinRecSeq
									AND IMWE.Identifier		= 15			-- Leave Code

							SELECT	  @msg		= 'Leave Code: '+CAST(@LeaveCode AS VARCHAR)+' does not exist in PRCo: '+CAST(@PRCompany AS VARCHAR)+'!'
									, @Desc		= 'Invalid Leave Code!'
									, @rcode	= 1

							INSERT Viewpoint.dbo.bIMWM 
								( ImportId, ImportTemplate, Form, RecordSeq, Identifier, Error, Message)
								
							VALUES (@ImportId, @ImportTemplate, @Form, @MinRecSeq, 15, 50000, @msg)

						END
*/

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

GRANT EXECUTE ON OBJECT::dbo.cspBIG_IMDefaultsADPJCCB TO VCSUsers
