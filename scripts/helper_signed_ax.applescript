on run argv
    set wanted to (item 1 of argv) as integer
    set operation to item 2 of argv
    with timeout of 12 seconds
        tell application "System Events"
            set targetProcess to first application process whose unix id is wanted
            tell targetProcess
                if operation is "toggle" then
                    set frontmost to true
                    repeat with w in (get windows)
                        if name of w is in {"Settings", "Watt? Settings"} then
                            repeat with e in (get entire contents of w)
                                try
                                    if value of attribute "AXIdentifier" of e is "settings.appEnergyImpact" then
                                        perform action "AXPress" of e
                                        return "toggled App energy impact"
                                    end if
                                end try
                            end repeat
                        end if
                    end repeat
                    error "Settings app energy toggle missing"
                else if operation is "panel" then
                    repeat with w in (get windows)
                        if name of w is in {"Settings", "Watt? Settings"} then
                            try
                                click value of attribute "AXCloseButton" of w
                            end try
                        end if
                    end repeat
                    if (count of menu bars) < 2 then error "status menu unavailable"
                    click menu bar item 1 of menu bar 2
                    return "clicked status item"
                else if operation is "read" then
                    set output to ""
                    repeat with w in (get windows)
                        repeat with e in (get entire contents of w)
                            try
                                if role of e is "AXStaticText" then
                                    set lineText to (get value of e) as text
                                    set output to output & lineText & linefeed
                                end if
                            end try
                        end repeat
                    end repeat
                    return output
                end if
            end tell
        end tell
    end timeout
end run
