	DECLARE @UnionDednLiab TABLE
		( UnionCode			VARCHAR(30)
		, ClassCode			VARCHAR(30)
		, EffectiveDate		VARCHAR(100)
		, BenefitName		VARCHAR(100)
		, RateAmt			DECIMAL(12,6)
		, RateType			VARCHAR(100)
		, AppliedTo			VARCHAR(100)
		, PaidHours			CHAR(1)
		, Memo				VARCHAR(100)
		, Deduction			VARCHAR(100)
		, Earnings			VARCHAR(100)
		, ReduceCashFringe	CHAR(1)
		, PRCo				INT
		, EDLType			CHAR(1)
		, EDLCode			INT)

	; WITH UnionEDL_CTE AS(
		SELECT	  PRCo			= PRTD.PRCo
				, Craft			= PRTD.Craft
				, Class			= PRTD.Class
				, EffectiveDate	= PRCM.EffectiveDate
				, EDLType		= PRDL.DLType
				, EDLCode		= PRTD.DLCode
				, EDLCodeDesc	= PRDL.Description
				, NewRate		= PRTD.NewRate
				, RateType		= DDCI.DisplayValue
				, Sort			= 'D2'
		FROM bPRTD PRTD
			JOIN bPRCM PRCM
				ON	PRTD.PRCo		= PRCM.PRCo
				AND PRTD.Craft		= PRCM.Craft
			JOIN bPRDL PRDL
				ON	PRTD.PRCo		= PRDL.PRCo
				AND PRTD.DLCode		= PRDL.DLCode
			LEFT JOIN vDDCI DDCI
				ON	DDCI.ComboType	= 'PRDLMethods'
				AND PRDL.Method		= DDCI.DatabaseValue
		WHERE PRDL.DLType	= 'D'	-- Craft/Class Template Dedn

		UNION ALL

		SELECT	  PRCo			= PRTF.PRCo
				, Craft			= PRTF.Craft
				, Class			= PRTF.Class
				, EffectiveDate	= PRCM.EffectiveDate
				, EDLType		= 'E'
				, EDLCode		= PRTF.EarnCode
				, EDLCodeDesc	= PREC.Description
				, NewRate		= PRTF.NewRate
				, RateType		= DDCI.DisplayValue
				, Sort			= 'E2'
		FROM bPRTF PRTF
			JOIN bPRCM PRCM
				ON	PRTF.PRCo		= PRCM.PRCo
				AND PRTF.Craft		= PRCM.Craft
			JOIN bPREC PREC
				ON	PRTF.PRCo		= PREC.PRCo
				AND PRTF.EarnCode	= PREC.EarnCode
			LEFT JOIN vDDCI DDCI
				ON	DDCI.ComboType	= 'PREarnMethods'
				AND PREC.Method		= DDCI.DatabaseValue -- Craft/Class Template Addon Earning

		UNION ALL
			
		SELECT	  PRCo			= PRCD.PRCo
				, Craft			= PRCD.Craft
				, Class			= PRCD.Class
				, EffectiveDate	= PRCM.EffectiveDate
				, EDLType		= PRDL.DLType
				, EDLCode		= PRCD.DLCode
				, EDLCodeDesc	= PRDL.Description
				, NewRate		= PRCD.NewRate
				, RateType		= DDCI.DisplayValue
				, Sort			= 'D1' 
		FROM bPRCD PRCD
			JOIN bPRCM PRCM
				ON	PRCD.PRCo		= PRCM.PRCo
				AND PRCD.Craft		= PRCM.Craft
			JOIN bPRDL PRDL
				ON	PRCD.PRCo		= PRDL.PRCo
				AND PRCD.DLCode		= PRDL.DLCode
			LEFT JOIN vDDCI DDCI
				ON	DDCI.ComboType	= 'PRDLMethods'
				AND PRDL.Method		= DDCI.DatabaseValue
		WHERE PRDL.DLType	= 'D'		-- Craft/Class Dedn/Liab
		
		UNION ALL

		SELECT	  PRCo			= PRCF.PRCo
				, Craft			= PRCF.Craft
				, Class			= PRCF.Class
				, EffectiveDate	= PRCM.EffectiveDate
				, EDLType		= 'E'
				, EDLCode		= PRCF.EarnCode
				, EDLCodeDesc	= PREC.Description
				, NewRate		= PRCF.NewRate
				, RateType		= DDCI.DisplayValue
				, Sort			= 'E1'
		FROM bPRCF PRCF
			JOIN bPRCM PRCM
				ON	PRCF.PRCo		= PRCM.PRCo
				AND PRCF.Craft		= PRCM.Craft
			JOIN bPREC PREC
				ON	PRCF.PRCo		= PREC.PRCo
				AND PRCF.EarnCode	= PREC.EarnCode
			LEFT JOIN vDDCI DDCI
				ON	DDCI.ComboType	= 'PREarnMethods'
				AND PREC.Method		= DDCI.DatabaseValue) -- Craft/Class Template Addon Earning	

	, Ranked_CTE AS(
		SELECT	  PRCo
				, Craft
				, Class
				, EffectiveDate
				, EDLType
				, EDLCode
				, EDLCodeDesc
				, NewRate
				, RateType
				, Sort
				, RowNum	= ROW_NUMBER() OVER(PARTITION BY PRCo, Craft, Class, EDLType, EDLCode ORDER BY Sort DESC)
		FROM UnionEDL_CTE)

	INSERT INTO @UnionDednLiab 
		( UnionCode, ClassCode, EffectiveDate, BenefitName, RateAmt, RateType, AppliedTo, PaidHours, Memo, Deduction, Earnings, ReduceCashFringe, PRCo, EDLType, EDLCode)

	SELECT	  UnionCode				= A.Craft
			, ClassCode				= A.Class
			, EffectiveDate			= CONVERT(VARCHAR(10), A.EffectiveDate,101)
			, BenefitName			= A.EDLCodeDesc
			, RateAmt				= A.NewRate
			, RateType				= A.RateType
			, AppliedTo				= ''
			, PaidHours				= ''
			, Memo					= ''
			, Deduction				= CASE WHEN A.EDLType <> 'E' THEN CAST(A.EDLCode AS VARCHAR) ELSE '' END
			, Earnings				= CASE WHEN A.EDLType  = 'E' THEN CAST(A.EDLCode AS VARCHAR) ELSE '' END
			, ReduceCashFringe		= ''
			, PRCo					= A.PRCo		
			, EDLType				= A.EDLType	
			, EDLCode				= A.EDLCode	
	FROM Ranked_CTE A
	WHERE	A.RowNum = 1
	
	SELECT	  A.UnionCode
			, A.ClassCode
			, A.EffectiveDate
			, A.BenefitName
			, A.RateAmt
			, A.RateType
			, A.AppliedTo
			, A.PaidHours
			, A.Memo
			, A.Deduction
			, A.Earnings
			, A.ReduceCashFringe
	FROM @UnionDednLiab A
	ORDER BY A.PRCo, A.UnionCode, A.ClassCode, CASE WHEN A.EDLType = 'E' THEN 1 ELSE 2 END , A.EDLCode;
