
-- Union Earn/Dedn Codes
	DECLARE @UnionDednLiab TABLE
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
		, ReduceCashFringe	VARCHAR(100))

-- Union_Benefits_Fringes
	-- PR Craft/Classes
		DECLARE @CraftClasses TABLE
			( PRCo				INT
			, Craft				VARCHAR(100)
			, Class				VARCHAR(100)
			, EffectiveDate		SMALLDATETIME
			, EDLType			CHAR(1)
			, EDLCode			INT
			, EDLCodeDesc		VARCHAR(100)
			, RateAmt			DECIMAL(12,6)
			, RateType			VARCHAR(100)
			, Memo				VARCHAR(100)
			, Src				VARCHAR(100))
		
		INSERT INTO @CraftClasses
			(PRCo, Craft, Class, EffectiveDate, EDLType, EDLCode, EDLCodeDesc, RateAmt, RateType, Memo, Src)

		SELECT DISTINCT
			  PRCo				= PRCD.PRCo
			, Craft				= UPPER(PRCD.Craft)
			, Class				= UPPER(dbo.cfnBIG_RemoveSpecialCharacters(PRCD.Class))
			, EffectiveDate		= PRCM.EffectiveDate
			, EDLType			= PRDL.DLType
			, EDLCode			= PRCD.DLCode
			, EDLCodeDesc		= PRDL.EDLCodeDesc
			, RateAmt			= PRCD.NewRate
			, RateType			= PRDL.Method
			, Memo				= ISNULL(PRDL.ADPCode,'')
			, Src				= 'PRCC'
		FROM bPRCD PRCD
			JOIN bPRCO PRCO
				ON	PRCD.PRCo		= PRCO.PRCo
				AND PRCO.udADPYN	= 'Y'
			JOIN bPRCC PRCC
				ON	PRCD.PRCo		= PRCC.PRCo
				AND PRCD.Craft		= PRCC.Craft
				AND PRCD.Class		= PRCC.Class
			JOIN bPRCM PRCM
				ON	PRCC.PRCo		= PRCM.PRCo
				AND PRCC.Craft		= PRCM.Craft
			JOIN (SELECT PRCo, DLType, DLCode, EDLCodeDesc = UPPER((Description)), Method, ADPCode = udADPCode FROM bPRDL) PRDL
				ON	PRCD.PRCo		= PRDL.PRCo
				AND PRCD.DLCode		= PRDL.DLCode
		WHERE PRCD.NewRate <> 0

		UNION ALL
		
		SELECT DISTINCT 
			  PRCo				= PRCF.PRCo
			, Craft				= UPPER(PRCF.Craft)
			, Class				= UPPER(dbo.cfnBIG_RemoveSpecialCharacters(PRCF.Class))
			, EffectiveDate		= PRCM.EffectiveDate
			, EDLType			= 'E'
			, EDLCode			= PRCF.EarnCode
			, EDLCodeDesc		= PREC.EDLCodeDesc
			, RateAmt			= PRCF.NewRate
			, RateType			= PREC.Method
			, Memo				= ''
			, Src				= 'PRCC'
		FROM bPRCF PRCF
			JOIN bPRCC PRCC
				ON	PRCF.PRCo		= PRCC.PRCo
				AND PRCF.Craft		= PRCC.Craft
				AND PRCF.Class		= PRCC.Class
			JOIN bPRCM PRCM
				ON	PRCC.PRCo		= PRCM.PRCo
				AND PRCC.Craft		= PRCM.Craft
			JOIN bPRCO PRCO
				ON	PRCF.PRCo		= PRCO.PRCo
				AND PRCO.udADPYN	= 'Y'
			LEFT JOIN (SELECT PRCo, EDLType = 'E', EDLCode = EarnCode, EDLCodeDesc = UPPER((Description)), Method FROM bPREC ) PREC
				ON	PRCF.PRCo		= PREC.PRCo
				AND PRCF.EarnCode	= PREC.EDLCode
		WHERE PRCF.NewRate <> 0

	-- PR Crafts
		DECLARE @Crafts TABLE
			( PRCo				INT
			, Craft				VARCHAR(100)
			, Class				VARCHAR(100)
			, EffectiveDate		SMALLDATETIME
			, EDLType			CHAR(1)
			, EDLCode			INT
			, EDLCodeDesc		VARCHAR(100)
			, RateAmt			DECIMAL(12,6)
			, RateType			VARCHAR(100)
			, Memo				VARCHAR(100)
			, Src				VARCHAR(100))
		
		INSERT INTO @Crafts
			(PRCo, Craft, Class, EffectiveDate, EDLType, EDLCode, EDLCodeDesc, RateAmt, RateType, Memo, Src)

		SELECT DISTINCT
			  PRCo				= PRCI.PRCo
			, Craft				= UPPER(PRCI.Craft)
			, Class				= UPPER(PRCC.Class)
			, EffectiveDate		= PRCM.EffectiveDate
			, EDLType			= PRCI.EDLType
			, EDLCode			= PRCI.EDLCode
			, EDLCodeDesc		= CASE WHEN PRCI.EDLType = 'E' THEN PREC.EDLCodeDesc ELSE PRDL.EDLCodeDesc END
			, RateAmt			= PRCI.NewRate
			, RateType			= CASE WHEN PRCI.EDLType = 'E' THEN PREC.Method ELSE PRDL.Method END
			, Memo				= CASE WHEN PRCI.EDLType = 'E' THEN '' ELSE ISNULL(PRDL.ADPCode,'') END
			, Src				= 'PRCM'
		FROM bPRCI PRCI
			JOIN bPRCO PRCO
				ON	PRCI.PRCo		= PRCO.PRCo
				AND PRCO.udADPYN	= 'Y'
			JOIN bPRCM PRCM
				ON	PRCI.PRCo		= PRCM.PRCo
				AND PRCI.Craft		= PRCM.Craft			
			LEFT JOIN (SELECT PRCo, DLType, DLCode, EDLCodeDesc = UPPER((Description)), Method, ADPCode = udADPCode FROM bPRDL) PRDL
				ON	PRCI.PRCo		= PRDL.PRCo
				AND PRCI.EDLType	= PRDL.DLType
				AND PRCI.EDLCode	= PRDL.DLCode
			LEFT JOIN (SELECT PRCo, EDLType = 'E', EDLCode = EarnCode, EDLCodeDesc = UPPER((Description)), Method FROM bPREC) PREC
				ON	PRCI.PRCo			= PREC.PRCo
				AND PRCI.EDLType		= 'E'
				AND PRCI.EDLCode		= PREC.EDLCode
			JOIN (SELECT DISTINCT PRCo, Craft, Class = dbo.cfnBIG_RemoveSpecialCharacters(Class) FROM bPRCC) PRCC
				ON	PRCI.PRCo			= PRCC.PRCo
				AND PRCI.Craft			= PRCC.Craft
		WHERE PRCI.NewRate <> 0

; WITH CTE AS(
SELECT	  x.PRCo, x.EDLType, x.EDLCode, x.EDLCodeDesc
		, ADPCode = CASE 	WHEN EDLCode IN(251,359) AND EDLCodeDesc LIKE '%401%' THEN '401'
							WHEN EDLCode IN(256,356) AND EDLCodeDesc LIKE '%TR%N%' THEN 'AT'
							WHEN EDLCode IN(248,251) AND EDLCodeDesc LIKE '%ANN%' THEN 'ANN'
							WHEN EDLCode IN(258,358) AND EDLCodeDesc LIKE '%APPR%' THEN 'APP'
							WHEN EDLCode IN(266) AND EDLCodeDesc LIKE '%CAR%TRAI%'THEN 'CIT'
							WHEN EDLCode IN(257) AND REPLACE(EDLCodeDesc,'.','') LIKE '%LECET%' THEN 'NWL'
							WHEN EDLCode IN(245,345) AND EDLCodeDesc LIKE '%HEAL%' THEN 'HW'
							WHEN EDLCode IN(246,346) AND EDLCodeDesc LIKE '%SUBS%' THEN 'SAP'
							WHEN EDLCode IN(247) AND EDLCodeDesc LIKE '%UNI%CON%AD%' THEN 'UCA'
							WHEN EDLCode IN(250,350) AND EDLCodeDesc LIKE '%PEN%' THEN 'PEN'
							WHEN EDLCode IN(262) AND EDLCodeDesc LIKE '%PTO%' THEN 'PTO'
							WHEN EDLCode IN(262) AND EDLCodeDesc LIKE '%NEB%' THEN 'NEB'
							WHEN EDLCode IN(265) AND EDLCodeDesc LIKE '%NEC%' THEN 'NEC'
							WHEN EDLCode IN(263) AND EDLCodeDesc LIKE '%LMC%' THEN 'LMC'
					 ELSE '' END
FROM(
SELECT DISTINCT PRCo, EDLType, EDLCode, EDLCodeDesc FROM @CraftClasses
UNION ALL
SELECT DISTINCT PRCo, EDLType, EDLCode, EDLCodeDesc FROM @Crafts) x
	JOIN bPRDL PRDL
		ON	x.PRCo		= PRDL.PRCo
		AND x.EDLType	= PRDL.DLType
		AND x.EDLCode	= PRDL.DLCode
	JOIN bGLAC GLAC
		ON	PRDL.GLCo	= GLAC.GLCo
		AND PRDL.GLAcct	= GLAC.GLAcct
WHERE EDLType = 'L' --AND EDLCodeDesc LIKE '%AN%'
GROUP BY x.PRCo, x.EDLType, x.EDLCode, x.EDLCodeDesc 
--ORDER BY CASE EDLType WHEN 'E' THEN 1 WHEN 'D' THEN 2 ELSE 3 END, EDLCode, PRCo
)
