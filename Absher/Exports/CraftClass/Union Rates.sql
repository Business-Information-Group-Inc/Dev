DECLARE @UnionRates TABLE
	( UnionCode			VARCHAR(30)
	, ClassCode			VARCHAR(30)
	, EffectiveDate		VARCHAR(100)
	, UnionRate			VARCHAR(100)
	, Shift2			VARCHAR(100)
	, Shift3			VARCHAR(100)
	, PRCo				INT)

;WITH PRTP_CTE AS(
	SELECT	  PRCo			= PRTP.PRCo
			, Craft			= PRTP.Craft
			, Class			= PRTP.Class
			, EffectiveDate	= PRCM.EffectiveDate
			, NewRate		= PRTP.NewRate
			, RowNum		= ROW_NUMBER() OVER(PARTITION BY  PRTP.PRCo, PRTP.Craft, PRTP.Class, PRCM.EffectiveDate ORDER BY PRTP.Shift)
			, Sort			= 'R2'
	FROM bPRTP PRTP
		JOIN bPRCM PRCM
			ON	PRTP.PRCo		= PRCM.PRCo
			AND PRTP.Craft		= PRCM.Craft) -- Craft/Class Template Pay Rates

, PRCP_CTE AS(
	SELECT	  PRCo			= PRCP.PRCo
			, Craft			= PRCP.Craft
			, Class			= PRCP.Class
			, EffectiveDate	= PRCM.EffectiveDate
			, NewRate		= PRCP.NewRate
			, RowNum		= ROW_NUMBER() OVER(PARTITION BY  PRCP.PRCo, PRCP.Craft, PRCP.Class, PRCM.EffectiveDate ORDER BY PRCP.Shift)
			, Sort			= 'R1'
	FROM bPRCP PRCP
		JOIN bPRCM PRCM
			ON	PRCP.PRCo		= PRCM.PRCo
			AND PRCP.Craft		= PRCM.Craft)	-- Craft/Class Pay Rates

, UnionRates_CTE AS(
	SELECT	  PRCo
			, Craft
			, Class
			, EffectiveDate
			, NewRate
			, RowNum
			, Sort
	FROM PRTP_CTE

	UNION ALL

	SELECT	  PRCo
			, Craft
			, Class
			, EffectiveDate
			, NewRate
			, RowNum
			, Sort
	FROM PRCP_CTE)

, RankedRates_CTE AS(
	SELECT	  PRCo
			, Craft
			, Class
			, EffectiveDate
			, NewRate
			, RowNum
			, Sort
			, SortRowNum	= ROW_NUMBER() OVER(PARTITION BY  PRCo, Craft, Class, EffectiveDate, RowNum ORDER BY Sort DESC)
	FROM UnionRates_CTE)

INSERT INTO @UnionRates 
	( UnionCode, ClassCode, EffectiveDate, UnionRate, Shift2, Shift3, PRCo)

SELECT	  UnionCode		= Craft
		, ClassCode		= Class
		, EffectiveDate	= CONVERT(VARCHAR(10), EffectiveDate,101)
		, UnionRate		= ISNULL(MAX(CASE WHEN RowNum = 1 THEN CAST(NewRate AS VARCHAR) END),'')
		, Shift2		= ISNULL(MAX(CASE WHEN RowNum = 2 THEN CAST(NewRate AS VARCHAR) END),'')
		, Shift3		= ISNULL(MAX(CASE WHEN RowNum = 3 THEN CAST(NewRate AS VARCHAR) END),'')
		, PRCo
FROM RankedRates_CTE
WHERE SortRowNum = 1
GROUP BY  Craft
		, Class
		, EffectiveDate
		, PRCo


SELECT * FROM @UnionRates