-- Builds a project in the Xcode app, for the device with the UDID in the second argument.
-- Usage: osascript tools/xcode_gui_build.applescript /absolute/path/HIDPhone.xcodeproj UDID
--
-- `make ios-provision` runs it. The Xcode app holds the signed-in Apple Account, so this build can create
-- App IDs and provisioning profiles. `xcodebuild` in an agent shell found no account and can only reuse them.
on run argv
	set projectPath to item 1 of argv
	set udid to item 2 of argv
	tell application "Xcode"
		set doc to open projectPath
		repeat until loaded of doc
			delay 0.5
		end repeat
		set dest to missing value
		repeat with candidate in (every run destination of doc)
			try
				if (device identifier of device of candidate) is udid then set dest to candidate
			end try
		end repeat
		if dest is missing value then error "Xcode lists no run destination for the device " & udid
		set active run destination of doc to dest
		-- Xcode cancels a build that starts while it still reloads a project file that `xcodegen` just rewrote.
		repeat 5 times
			set outcome to build doc
			repeat until completed of outcome
				delay 0.5
			end repeat
			if (status of outcome) is not cancelled then exit repeat
			delay 2
		end repeat
		set report to ""
		repeat with problem in (build errors of outcome)
			set report to report & "error: " & (message of problem) & linefeed
		end repeat
		repeat with problem in (build warnings of outcome)
			set report to report & "warning: " & (message of problem) & linefeed
		end repeat
		if (status of outcome) is not succeeded then error "Xcode build " & (status of outcome as text) & linefeed & report
		return report & "Xcode build succeeded"
	end tell
end run
