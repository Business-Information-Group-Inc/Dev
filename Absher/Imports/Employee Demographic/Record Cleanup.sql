DECLARE	  @ImportId			VARCHAR(100) = 'ADPEMPLTEST'
		, @ImportTemplate 	VARCHAR(100) = 'ADPEmpl'
		, @Form				VARCHAR(100) = 'PREmpl'
		, @RecType			VARCHAR(100) = 'PREH'

SELECT	  IMWEDetail.RecordSeq
		, DDUD.ColumnName
		, IMWEDetail.UploadVal
FROM IMWEDetail
	JOIN bIMTD IMTD 
		ON	IMTD.ImportTemplate	= IMWEDetail.ImportTemplate 
		AND IMTD.RecordType		= IMWEDetail.RecordType 
		AND IMTD.Identifier		= IMWEDetail.Identifier
	LEFT JOIN bDDUD DDUD 
		ON	DDUD.Form			= IMWEDetail.Form 
		AND DDUD.Identifier		= IMWEDetail.Identifier
	LEFT JOIN DDDTShared DDDT 
		ON	IMTD.Datatype		= DDDT.Datatype 
	WHERE	IMWEDetail.ImportId				= @ImportId
		AND IMWEDetail.ImportTemplate		= @ImportTemplate
		AND IMWEDetail.Form					= @Form
ORDER BY IMWEDetail.RecordSeq, IMWEDetail.Identifier
