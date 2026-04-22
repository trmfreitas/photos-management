--------------------------------------------------
-- GLOBALS
--------------------------------------------------
global step
global exportFolder
global exportFolderTmp_Orig
global exportFolderTmp_Processed
global processAlbumName

--------------------------------------------------
-- CONFIG
--------------------------------------------------
set exportFolderTmp_Orig to "S3 1TB:exported:tmp_orig"
set exportFolderTmp_Processed to "S3 1TB:exported:tmp_processed"
set exportFolder to "S3 1TB:exported"
set processAlbumName to "SYS-NotExported"

--------------------------------------------------
-- HELPERS
--------------------------------------------------

on isFolderEmpty(folderPath)
	with timeout of 3600 seconds
		do shell script "rm -f " & quoted form of POSIX path of folderPath & "/.DS_Store"
		set cmd to "find " & quoted form of POSIX path of folderPath & " -mindepth 1 ! -name '.DS_Store' -print -quit"
		set result to do shell script cmd
		return result = ""
	end timeout
end isFolderEmpty


on setExported(p)
	tell application "Photos"
		set step to "setting exported keyword"
		set kws to keywords of p
		if kws does not contain "exportedT" then
			set keywords of p to kws & "exportedT"
		end if
	end tell
end setExported


on getProcessedFilename(origFilename, dirPath)
	with timeout of 3600 seconds
		
		set quotedDir to quoted form of POSIX path of dirPath
		
		if origFilename ends with ".HEIC" then
			-- Look for first .jpg or .jpeg file
			set cmd to "find " & quotedDir & " -maxdepth 1 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' \\) -print -quit"
		else
			-- Return first file that is NOT .xmp
			set cmd to "find " & quotedDir & " -maxdepth 1 -type f ! -iname '*.xmp' -print -quit"
		end if
		
		set resultPath to do shell script cmd
		
		if resultPath is not "" then
			-- Extract just the filename
			return do shell script "basename " & quoted form of POSIX path of resultPath
		end if
		
	end timeout
	
	return ""
end getProcessedFilename

on getAlbumForPhoto(p)
	tell application "Photos"
		set step to "getting album keyword"
		set kws to keywords of p
		if kws is missing value then
			return ""
		end if
		repeat with k in kws
			set kt to k as text
			if kt starts with "a:" then
				return text 3 thru -1 of kt
			end if
		end repeat
	end tell
	return ""
end getAlbumForPhoto


on takeXmp(origFilename, processedFilename)
	set step to "extracting xmp"
	
	-- processed file EXISTS → alias is OK
	set tpout to quoted form of POSIX path of ((exportFolderTmp_Processed & ":" & processedFilename) as alias)
	
	-- output file does NOT exist yet → STRING PATH ONLY
	set tpoutxmp to quoted form of POSIX path of (exportFolderTmp_Processed & ":" & origFilename & ".xmp")
	
	do shell script "/opt/homebrew/bin/exiftool -o " & tpoutxmp & " -all:all -tagsfromfile " & tpout
	do shell script "rm -f " & tpout
end takeXmp


on finalize(p, albumName, filename)
	set step to "finalizing for " & (id of p)
	set epochNow to do shell script "date +%s"
	
	-- destination paths (DO NOT use alias — folder may not exist yet)
	set outDir to quoted form of POSIX path of (exportFolder & ":" & albumName)
	set outXmp to quoted form of POSIX path of (exportFolder & ":" & albumName & ":" & epochNow & "_" & filename & ".xmp")
	set outOrig to quoted form of POSIX path of (exportFolder & ":" & albumName & ":" & epochNow & "_" & filename)
	
	-- temp folders DO exist
	set tmpOrig to quoted form of POSIX path of (exportFolderTmp_Orig as alias)
	set tmpProcXmp to quoted form of POSIX path of (exportFolderTmp_Processed & ":" & filename & ".xmp")
	
	set step to "move files to exported"
	do shell script "mkdir -p " & outDir
	do shell script "cd " & tmpOrig & " && for f in * ; do mv -- \"$f\" \"" & epochNow & "_$f\" ; done"
	do shell script "mv " & tmpOrig & "/* " & outDir & " && mv " & tmpProcXmp & " " & outXmp with error handling
	do shell script "/opt/homebrew/bin/exiftool -TagsFromFile " & outXmp & " '-FileModifyDate<XMP:DateTimeOriginal' " & outOrig
end finalize



on doExport(p)
	with timeout of 3600 seconds
		tell application "Photos"
			try
				log "exporting " & (id of p)
				
				set step to "export originals"
				export {p} to (exportFolderTmp_Orig as alias) with using originals
				
				set step to "export rendered"
				export {p} to (exportFolderTmp_Processed as alias) without using originals
				
			on error errMsg
				log "Error doExport, step " & step & " " & errMsg
				error errMsg
			end try
		end tell
	end timeout
end doExport

on markFailed(p)
	tell application "Photos"
		set kws to keywords of p
		if kws does not contain "exportFailed" then
			set keywords of p to kws & "exportFailed"
		end if
	end tell
end markFailed

on archiveTempFolders()
	set step to "archiving temp folders"
	set epochNow to do shell script "date +%s"
	
	set errOrig to quoted form of POSIX path of (exportFolder & ":error_tmp_orig_" & epochNow)
	set errProc to quoted form of POSIX path of (exportFolder & ":error_tmp_processed_" & epochNow)
	
	set tmpOrig to quoted form of POSIX path of (exportFolderTmp_Orig as alias)
	set tmpProc to quoted form of POSIX path of (exportFolderTmp_Processed as alias)
	
	do shell script "mkdir -p " & errOrig & " " & errProc
	
	-- move contents if any (avoid shell errors)
	do shell script "sh -c 'ls -A " & tmpOrig & " >/dev/null 2>&1 && mv " & tmpOrig & "/* " & errOrig & " || true'"
	do shell script "sh -c 'ls -A " & tmpProc & " >/dev/null 2>&1 && mv " & tmpProc & "/* " & errProc & " || true'"
end archiveTempFolders

--------------------------------------------------
-- MAIN
--------------------------------------------------

if not my isFolderEmpty(exportFolderTmp_Orig) or not my isFolderEmpty(exportFolderTmp_Processed) then
	log "Temp folders not empty, aborting"
	return
end if

tell application "Photos"
	set theAlbum to first album whose name is processAlbumName
end tell

tell application "Photos"
	set i to 1
	repeat with anItem in media items of theAlbum
		
		set itemName to filename of anItem
		log "Processing item " & i
		
		try
			set startTime to current date
			set outAlbumName to my getAlbumForPhoto(anItem)
			if outAlbumName is not "" then
				
				my doExport(anItem)
				
				set processedFilename to my getProcessedFilename(itemName, exportFolderTmp_Processed)
				if processedFilename is "" then error "No processed file"
				
				my takeXmp(itemName, processedFilename)
				my finalize(anItem, outAlbumName, itemName)
				my setExported(anItem)
				
				if not my isFolderEmpty(exportFolderTmp_Orig) or not my isFolderEmpty(exportFolderTmp_Processed) then
					error "Temp folders not empty after finalize"
				end if
				
				set endTime to current date
				set elapsedSeconds to (endTime - startTime)
				log "-> processing took " & elapsedSeconds & " seconds"
				
				set i to i + 1
			else
				log "Skipping (no album keyword): " & itemName
				set i to i + 1
			end if
		on error errMsg
			log "ERROR: " & itemName & " | step=" & step & " | error=" & errMsg
			
			try
				my markFailed(anItem)
				my archiveTempFolders()
			on error archiveErr
				log "ERROR while archiving temp folders: " & archiveErr
				exit repeat
			end try
			
			set i to i + 1
		end try
	end repeat
end tell

log "Export complete"
