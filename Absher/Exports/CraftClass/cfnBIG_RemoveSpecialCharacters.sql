CREATE OR ALTER FUNCTION dbo.cfnBIG_RemoveSpecialCharacters
	( @Value VARCHAR(255))

RETURNS VARCHAR(255)
AS
BEGIN

	WHILE PATINDEX(
		'%[^A-Za-z0-9]%',
		@Value COLLATE Latin1_General_BIN2
	) > 0
		BEGIN
			SET @Value = STUFF(
				  @Value
				, PATINDEX(
					'%[^A-Za-z0-9]%',
					@Value COLLATE Latin1_General_BIN2
				  )
				, 1
				, ''
			);
		END;

	RETURN @Value;

END;
GO