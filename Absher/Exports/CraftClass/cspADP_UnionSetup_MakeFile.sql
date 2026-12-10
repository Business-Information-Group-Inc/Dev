USE [Viewpoint]
GO
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

CREATE OR ALTER PROCEDURE [dbo].[cspADP_UnionSetup_MakeFile]
/****************************************************************************************************
    Project:    Absher ADP Data Export
    Author:     Jake Fisher, Business Information Group

    Purpose:    Compile necessary PR Craft Class data to generate file for ADP Upload.
					- Union Fringe Benefits
					- Union Rates

    Parameters:

    Requirements:

    Change Log:

        20260515    BIG Jake Fisher Initial Development
****************************************************************************************************/
( @PRCo		INT = 0)
AS

BEGIN TRY

    SET NOCOUNT ON;

    DECLARE   @ErrSeverity     INT             = 0
            , @ErrState        INT             = 0
            , @ErrMsg          VARCHAR(MAX)    = '';

  
-- Union Benefits Fringes
	IF OBJECT_ID('dbo.ctADPUnionFringBenefits') IS NULL 

	CREATE TABLE dbo.ctADPUnionFringBenefits
		( FileType          VARCHAR(100)
	    , UnionCode			VARCHAR(30)
		, ClassCode			VARCHAR(30)
		, ClassCodeDesc		VARCHAR(100)
		, EffectiveDate		VARCHAR(100)
		, BenefitName		VARCHAR(100)
		, RateAmt			DECIMAL(12,6)
		, RateType			VARCHAR(100)
		, AppliedTo			VARCHAR(100)
		, PaidHours			VARCHAR(100)
		, Memo				VARCHAR(100)
		, Deduction			VARCHAR(100)
		, Earnings			VARCHAR(100)
		, ReduceCashFringe	VARCHAR(100));

	IF EXISTS(SELECT 1 FROM ctADPUnionFringBenefits) DELETE ctADPUnionFringBenefits

	-- Craft/Class Benefits
		DECLARE @CraftClassBen TABLE
			( PRCo				INT
			, ADPUnion			VARCHAR(100)
			, ADPClass			VARCHAR(100)
			, ADPClassDesc		VARCHAR(100)
			, EffectiveDate		SMALLDATETIME
			, EDLType			CHAR(1)
			, EDLCode			INT
			, EDLCodeDesc		VARCHAR(100)
			, RateAmt			DECIMAL(12,6)
			, RateType			VARCHAR(100)
			, Memo				VARCHAR(100))
		
		INSERT INTO @CraftClassBen
			(PRCo, ADPUnion, ADPClass, ADPClassDesc, EffectiveDate, EDLType, EDLCode, EDLCodeDesc, RateAmt, RateType, Memo)

		SELECT	  PRCo				= ADP.PRCo
				, ADPUnion			= ADP.ADPUnion
				, ADPClass			= ADP.ADPClass
				, ADPClassDesc		= ADP.ADPClassDesc
				, EffectiveDate		= PRCM.EffectiveDate
				, EDLType			= PRDL.DLType
				, EDLCode			= PRCD.DLCode
				, EDLCodeDesc		= PRDL.Description
				, RateAmt			= PRCD.NewRate
				, RateType			= PRDL.Method
				, Memo				= ISNULL(PRDL.udADPCode,'')
		FROM budADPUnionClasses ADP
			JOIN bPRCC PRCC
				ON	ADP.PRCo		= PRCC.PRCo
				AND ADP.Craft		= PRCC.Craft
				AND ADP.Class		= PRCC.Class
			JOIN bPRCM PRCM
				ON	ADP.PRCo		= PRCM.PRCo
				AND ADP.Craft		= PRCM.Craft
			JOIN bPRCD PRCD
				ON	ADP.PRCo		= PRCD.PRCo
				AND ADP.Craft		= PRCD.Craft
				AND ADP.Class		= PRCD.Class
			JOIN bPRDL PRDL
				ON	PRCD.PRCo		= PRDL.PRCo
				AND PRCD.DLCode		= PRDL.DLCode
				AND PRDL.DLType		= 'D'
		WHERE	ADP.PRCo	  = CASE WHEN @PRCo = 0 THEN ADP.PRCo ELSE @PRCo END
			AND PRCD.NewRate <> 0

		UNION ALL
		
		SELECT	  PRCo				= ADP.PRCo
				, ADPUnion			= ADP.ADPUnion
				, ADPClass			= ADP.ADPClass
				, ADPClassDesc		= ADP.ADPClassDesc
				, EffectiveDate		= PRCM.EffectiveDate
				, EDLType			= 'E'
				, EDLCode			= PRCF.EarnCode
				, EDLCodeDesc		= PREC.Description
				, RateAmt			= PRCF.NewRate
				, RateType			= PREC.Method
				, Memo				= ''
		FROM budADPUnionClasses ADP
			JOIN bPRCC PRCC
				ON	ADP.PRCo		= PRCC.PRCo
				AND ADP.Craft		= PRCC.Craft
				AND ADP.Class		= PRCC.Class
			JOIN bPRCM PRCM
				ON	ADP.PRCo		= PRCM.PRCo
				AND ADP.Craft		= PRCM.Craft
			JOIN bPRCF PRCF
				ON	ADP.PRCo		= PRCF.PRCo
				AND ADP.Craft		= PRCF.Craft
				AND ADP.Class		= PRCF.Class
			JOIN bPREC PREC
				ON	PRCF.PRCo		= PREC.PRCo
				AND PRCF.EarnCode	= PREC.EarnCode
		WHERE	ADP.PRCo	  = CASE WHEN @PRCo = 0 THEN ADP.PRCo ELSE @PRCo END
			AND PRCF.NewRate <> 0

	-- Craft Benefits
		DECLARE @CraftBen TABLE
			( PRCo				INT
			, ADPUnion			VARCHAR(100)
			, ADPClass			VARCHAR(100)
			, ADPClassDesc		VARCHAR(100)
			, EffectiveDate		SMALLDATETIME
			, EDLType			CHAR(1)
			, EDLCode			INT
			, EDLCodeDesc		VARCHAR(100)
			, RateAmt			DECIMAL(12,6)
			, RateType			VARCHAR(100)
			, Memo				VARCHAR(100))
		
		INSERT INTO @CraftBen
			(PRCo, ADPUnion, ADPClass, ADPClassDesc, EffectiveDate, EDLType, EDLCode, EDLCodeDesc, RateAmt, RateType, Memo)

		SELECT	  PRCo				= ADP.PRCo
				, ADPUnion			= ADP.ADPUnion
				, ADPClass			= ADP.ADPClass
				, ADPClassDesc		= ADP.ADPClassDesc
				, EffectiveDate		= PRCM.EffectiveDate
				, EDLType			= PRCI.EDLType
				, EDLCode			= PRCI.EDLCode
				, EDLCodeDesc		= CASE WHEN PRCI.EDLType = 'E' THEN PREC.Description ELSE PRDL.Description END
				, RateAmt			= PRCI.NewRate
				, RateType			= CASE WHEN PRCI.EDLType = 'E' THEN PREC.Method ELSE PRDL.Method END
				, Memo				= CASE WHEN PRCI.EDLType = 'E' THEN '' ELSE ISNULL(PRDL.udADPCode,'') END
		FROM budADPUnionClasses ADP
			JOIN bPRCM PRCM
				ON	ADP.PRCo		= PRCM.PRCo
				AND ADP.Craft		= PRCM.Craft
			JOIN bPRCI PRCI
				ON	ADP.PRCo		= PRCI.PRCo
				AND ADP.Craft		= PRCI.Craft
				AND PRCI.EDLType	<> 'L'
			LEFT JOIN bPRDL PRDL
				ON	PRCI.PRCo		= PRDL.PRCo
				AND PRCI.EDLType	= PRDL.DLType
				AND PRCI.EDLCode	= PRDL.DLCode
			LEFT JOIN bPREC PREC
				ON	PRCI.PRCo		= PREC.PRCo
				AND PRCI.EDLType	= 'E'
				AND PRCI.EDLCode	= PREC.EarnCode
		WHERE	ADP.PRCo	  = CASE WHEN @PRCo = 0 THEN ADP.PRCo ELSE @PRCo END
			AND PRCI.NewRate <> 0

	; WITH UnionBen_Base_CTE AS(
		SELECT DISTINCT * FROM @CraftClassBen 
		UNION ALL
		SELECT DISTINCT A.* FROM @CraftBen A 
		WHERE NOT EXISTS(	SELECT DISTINCT B.PRCo, B.ADPUnion, B.ADPClass, B.EDLType, B.EDLCode
							FROM @CraftClassBen B 
							WHERE	A.PRCo		= B.PRCo 
								AND A.ADPUnion		= B.ADPUnion 
								AND A.ADPClass		= B.ADPClass 
								AND A.EDLType	= B.EDLType 
								AND A.EDLCode	= B.EDLCode ))

	, UnionBen_RowNum_CTE AS(
		SELECT	  *
				, RowNum	= ROW_NUMBER() OVER(PARTITION BY ADPUnion, ADPClass, EDLType, EDLCode ORDER BY EffectiveDate DESC)
		FROM UnionBen_Base_CTE)

	INSERT INTO dbo.ctADPUnionFringBenefits
		( FileType, UnionCode, ClassCode, ClassCodeDesc, EffectiveDate, BenefitName, RateAmt, RateType, AppliedTo, PaidHours, Memo, Deduction, Earnings, ReduceCashFringe)

		SELECT	  FileType				= 'UnionBenefitsFringes'
				, UnionCode				= A.ADPUnion
				, ClassCode				= A.ADPClass
				, ClassCodeDesc			= A.ADPClassDesc
				, EffectiveDate			= CONVERT(VARCHAR(10), A.EffectiveDate, 101)
				, BenefitName			= (UPPER(A.EDLCodeDesc))
				, RateAmt				= A.RateAmt
				, RateType				= CASE WHEN A.RateType = 'H' THEN 'Hourly Rate' WHEN A.RateType = 'G' THEN 'Rate Percentage' ELSE '' END
				, AppliedTo				= 'Worked Hours'
				, PaidHours				= 'TRUE'
				, Memo					= A.Memo
				, Deduction				= CASE WHEN A.EDLType <> 'E' THEN CAST(A.EDLCode AS VARCHAR) ELSE '' END
				, Earnings				= CASE WHEN A.EDLType  = 'E' THEN CAST(A.EDLCode AS VARCHAR) ELSE '' END
				, ReduceCashFringe		= ''
		FROM UnionBen_RowNum_CTE A
		WHERE RowNum = 1
		ORDER BY A.ADPUnion, A.ADPClass, CASE A.EDLType WHEN 'E' THEN 1 ELSE 2 END, A.EDLCode

-- Union Rates
	IF OBJECT_ID('dbo.ctADPUnionRates') IS NULL 
	
	CREATE TABLE dbo.ctADPUnionRates 
		( FileType          VARCHAR(100)
		, UnionCode			VARCHAR(30)
		, ClassCode			VARCHAR(30)
		, ClassDesc			VARCHAR(100)
		, EffectiveDate		VARCHAR(100)
		, UnionRate			VARCHAR(100)
		, Shift2			VARCHAR(100)
		, Shift3			VARCHAR(100));

	IF EXISTS(SELECT 1 FROM ctADPUnionRates) DELETE ctADPUnionRates
        
-- Union Pay Rates
		DECLARE @CraftClassRates TABLE
			( PRCo				INT
			, ADPUnion			VARCHAR(100)
			, ADPClass			VARCHAR(100)
			, ADPClassDesc		VARCHAR(100)
			, EffectiveDate		SMALLDATETIME
			, Shift				INT
			, RateAmt			DECIMAL(12,6)
			, RowNum			INT)


		INSERT INTO @CraftClassRates
			(PRCo, ADPUnion, ADPClass, ADPClassDesc, EffectiveDate, Shift, RateAmt, RowNum)

		SELECT	  PRCo			= ADP.PRCo
        		, ADPUnion		= ADP.ADPUnion
				, ADPClass		= ADP.ADPClass
				, ADPClassDesc	= ADP.ADPClassDesc
        		, EffectiveDate	= PRCM.EffectiveDate
        		, Shift			= PRCP.Shift
				, RateAmt		= PRCP.NewRate
				, RowNum		= ROW_NUMBER() OVER(PARTITION BY ADP.ADPUnion, ADP.ADPClass, PRCP.Shift ORDER BY PRCM.EffectiveDate DESC)
        FROM budADPUnionClasses ADP
        	JOIN bPRCM PRCM
        		ON	ADP.PRCo		= PRCM.PRCo
        		AND ADP.Craft		= PRCM.Craft
			JOIN bPRCC PRCC
				ON	ADP.PRCo		= PRCC.PRCo
				AND ADP.Craft		= PRCC.Craft
				AND ADP.Class		= PRCC.Class
			JOIN bPRCP PRCP
				ON	ADP.PRCo		= PRCP.PRCo
				AND ADP.Craft		= PRCP.Craft
				AND ADP.Class		= PRCP.Class
		WHERE	ADP.PRCo	  = CASE WHEN @PRCo = 0 THEN ADP.PRCo ELSE @PRCo END

		; WITH UnionRates_Base_CTE AS(
			SELECT 	  FileType			= 'UnionRates'
					, ADPUnion			= A.ADPUnion
					, ADPClass			= A.ADPClass
					, ADPClassDesc		= A.ADPClassDesc
					, EffectiveDate		= A.EffectiveDate
					, UnionRate			= ISNULL(MAX(CASE WHEN A.Shift = 1 THEN CAST(A.RateAmt AS VARCHAR) END),'')
					, Shift2			= ISNULL(MAX(CASE WHEN A.Shift = 2 THEN CAST(A.RateAmt AS VARCHAR) END),'')
					, Shift3			= ISNULL(MAX(CASE WHEN A.Shift = 3 THEN CAST(A.RateAmt AS VARCHAR) END),'')
			FROM @CraftClassRates A
			WHERE RowNum = 1
			GROUP BY  A.ADPUnion, A.ADPClass, A.ADPClassDesc, A.EffectiveDate)

		INSERT INTO dbo.ctADPUnionRates 
			( FileType, UnionCode, ClassCode, ClassDesc, EffectiveDate, UnionRate, Shift2, Shift3)
        
        SELECT 	  FileType
                , UnionCode		= ADPUnion
        		, ClassCode		= ADPClass
        		, ClassDesc		= ADPClassDesc
				, EffectiveDate	= CONVERT(VARCHAR(10), EffectiveDate,101)
        		, UnionRate		
        		, Shift2
        		, Shift3
        FROM UnionRates_Base_CTE
		ORDER BY ADPUnion, ADPClass

END TRY

BEGIN CATCH

    SELECT  @ErrSeverity = ERROR_SEVERITY()
          , @ErrState    = ERROR_STATE()
          , @ErrMsg      = ERROR_MESSAGE();

    SELECT  MessageDateTime = GETDATE()
          , MessageText     = @ErrMsg
          , MessageSource   = 'cspADP_UnionSetup_MakeFile'
          , MessageType     = 'E';

    RAISERROR (@ErrMsg, @ErrSeverity, @ErrState);

END CATCH;

GO

GRANT EXECUTE ON cspADP_UnionSetup_MakeFile TO [public];
GRANT EXECUTE ON cspADP_UnionSetup_MakeFile TO [VCSUsers];
GO

EXEC cspADP_UnionSetup_MakeFile 0

SELECT * FROM dbo.ctADPUnionFringBenefits

SELECT *
FROM dbo.ctADPUnionRates 
--WHERE ClassDesc LIKE '%DO NOT USE%' OR ClassDesc LIKE '%DNU%'
--WHERE LEN(ClassCode) > 6
WHERE UnionCode LIKE '%EL%'
--GROUP BY UnionCode, ClassCode
--ORDER BY UnionCode, ClassCode