import XCTest

/// Presses through the app the way a finger does. Pictures and notes go to /tmp/shots on the Mac.
final class TouchCheck:XCTestCase {
    static let folder=URL(fileURLWithPath:"/tmp/shots",isDirectory:true)
    var app=XCUIApplication()
    override func setUp() {
        continueAfterFailure=true
        try? FileManager.default.createDirectory(at:Self.folder,withIntermediateDirectories:true)
        XCUIDevice.shared.orientation = .landscapeLeft
    }
    func note(_ text:String) {
        let url=Self.folder.appendingPathComponent("notes.txt"),line=Data((name+" "+text+"\n").utf8)
        if let handle=try? FileHandle(forWritingTo:url) {handle.seekToEndOfFile();handle.write(line);try? handle.close()} else {try? line.write(to:url)}
    }
    func shot(_ name:String,after seconds:Double=1.5) {
        Thread.sleep(forTimeInterval:seconds)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to:Self.folder.appendingPathComponent(name+".png"))
    }
    func launch(_ screen:String,_ more:[String]=[]) {
        app=XCUIApplication()
        app.launchArguments=["-uiCheck","-uiScreen",screen,"-uiLandscape","-AppleLanguages","(en)","-AppleLocale","en_AU"]+more
        app.launch()
    }
    /// Windows and menus come after the page behind them, so the last one is in front.
    func find(_ label:String,_ index:Int=0)->XCUIElement {
        let exact=NSPredicate(format:"label == %@",label),screen=app.frame
        let buttons=app.buttons.matching(exact).allElementsBoundByIndex.filter{$0.frame.real && screen.contains(CGPoint(x:$0.frame.midX,y:$0.frame.midY))}
        if index==0,let last=buttons.last {return last}
        if buttons.count>index {return buttons[index]}
        return app.descendants(matching:.any).matching(exact).element(boundBy:index)
    }
    @discardableResult func tap(_ label:String,_ index:Int=0,wait:Double=20)->Bool {
        let end=Date().addingTimeInterval(wait)
        while Date()<end {
            let item=find(label,index)
            if item.exists,item.frame.real {item.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();note("tapped "+label);return true}
            Thread.sleep(forTimeInterval:0.5)
        }
        note("MISSING "+label);return false
    }
    /// Reads the whole screen at once. A slow Mac cannot end the test with that.
    func has(_ text:String,wait:Double=15) {
        let end=Date().addingTimeInterval(wait);var found=false
        repeat {found=flat().contains{$0.label.contains(text)};if !found {Thread.sleep(forTimeInterval:0.5)}} while !found && Date()<end
        note((found ? "ok " : "NOT SEEN ")+text)
    }
    func hasNot(_ text:String) {note((flat().contains{$0.label.contains(text)} ? "STILL THERE " : "ok gone ")+text)}
    func away() {app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.97)).tap();Thread.sleep(forTimeInterval:1)}
    /// Everything on screen at one moment, so nothing can be gone while it is read.
    func flat()->[XCUIElementSnapshot] {
        guard let top=try? app.snapshot() else{return []}
        var all:[XCUIElementSnapshot]=[]
        func go(_ one:XCUIElementSnapshot) {all.append(one);one.children.forEach(go)}
        go(top);return all
    }
    func press(at point:CGPoint,_ seconds:Double=0) {
        let place=app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:point.x,dy:point.y))
        if seconds>0 {place.press(forDuration:seconds)} else {place.tap()}
    }
    /// Pulls one side of the page until a text is well on screen: the saves on the left, or the files on the right.
    @discardableResult func bring(_ words:String,files:Bool=false,pulls:Int=9)->CGRect? {
        let size=app.frame.size,line=size.width>700 && app.textFields["Search all files of this game"].exists ? size.width*0.33 : 0
        for n in 0..<pulls {
            let seen=flat().filter{$0.label.contains(words) && $0.frame.real && $0.frame.height<120 && $0.frame.width>4 && ($0.elementType != .button || $0.frame.width>60) && (line==0 || ($0.frame.midX>line)==files)}.map(\.frame)
            if let good=seen.first(where:{$0.midY>size.height*0.18 && $0.midY<size.height*0.93}) {return good}
            if n==pulls-1 {break}
            let up=seen.first.map{$0.midY>size.height*0.5} ?? true,x=line==0 ? 0.5 : files ? 0.62 : 0.16
            let from=app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:up ? 0.85 : 0.5)),to=app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:up ? 0.5 : 0.85))
            from.press(forDuration:0.05,thenDragTo:to);Thread.sleep(forTimeInterval:1)
        }
        note("NOT ON SCREEN "+words);return nil
    }
    /// Taps a save on the left, so its files are on the right.
    func dots(_ text:String) {
        // The saves of the made-up game have the same name. The size is on the right.
        if text.hasSuffix(" MB") {
            let rows=flat().filter{$0.label.contains("Day 12") && $0.frame.real && $0.frame.midX<app.frame.width*0.33 && $0.frame.height<120 && $0.frame.height>40}.map(\.frame)
            for row in rows {
                press(at:CGPoint(x:row.midX,y:row.midY));Thread.sleep(forTimeInterval:1.5)
                if flat().contains(where:{$0.label.contains(text) && $0.frame.midX>app.frame.width*0.33 && $0.frame.midY<app.frame.height*0.6 && $0.frame.midY>app.frame.height*0.25}) {note("chose "+text);return}
            }
            note("NO SAVE WITH \(text) among \(rows.count)");return
        }
        guard let line=bring(text) else{note("NO LINE "+text);return}
        press(at:CGPoint(x:line.midX,y:line.midY));note("chose "+text);Thread.sleep(forTimeInterval:1.5)
    }
    /// The three dots of the made-up saves, which all have the same name. They are in the order of their size.
    func menu(_ row:Int,wait:Double=10) {
        let end=Date().addingTimeInterval(wait)
        while Date()<end {
            let all=flat().filter{$0.elementType == .button && $0.label.hasPrefix("More for Day 12") && $0.frame.real}.map(\.frame).sorted{$0.midY<$1.midY}
            if all.indices.contains(row) {press(at:CGPoint(x:all[row].midX,y:all[row].midY));note("menu of save \(row)");Thread.sleep(forTimeInterval:1);return}
            Thread.sleep(forTimeInterval:0.5)
        }
        note("NO MENU \(row)")
    }
    /// The dots beside the buttons of the chosen save.
    func more() {
        let all=flat().filter{$0.elementType == .button && $0.label=="More" && $0.frame.real && $0.frame.midY>app.frame.height*0.12}.map(\.frame)
        guard let one=all.last else{note("NO DOTS");return}
        press(at:CGPoint(x:one.midX,y:one.midY));note("dots");Thread.sleep(forTimeInterval:1)
    }
    /// The keyboard explains itself once.
    func keyboard() {
        let go=app.buttons["Continue"].firstMatch;if go.waitForExistence(timeout:4) {go.tap();note("keyboard explained itself");Thread.sleep(forTimeInterval:1)}
    }
    func starts(_ words:String,wait:Double=15)->Bool {
        let one=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",words)).firstMatch
        guard one.waitForExistence(timeout:wait) else{note("MISSING "+words);return false}
        // Something with the same words can lie behind a window.
        if one.isHittable {one.tap()} else if let front=flat().last(where:{$0.label.hasPrefix(words) && $0.frame.real}) {press(at:CGPoint(x:front.frame.midX,y:front.frame.midY))}
        note("tapped "+words);Thread.sleep(forTimeInterval:1);return true
    }
    /// An answer in the app's own question. Its few words are part of the button.
    func answer(_ title:String,wait:Double=8) {
        let end=Date().addingTimeInterval(wait)
        while Date()<end {
            if let front=flat().last(where:{$0.elementType == .button && ($0.label==title || $0.label.hasPrefix(title+",")) && $0.frame.real})?.frame {press(at:CGPoint(x:front.midX,y:front.midY));note("answered "+title);Thread.sleep(forTimeInterval:1);return}
            Thread.sleep(forTimeInterval:0.5)
        }
        note("NO ANSWER "+title)
    }
    /// The system asks once whether the app may send notifications.
    func allow() {
        let answer=XCUIApplication(bundleIdentifier:"com.apple.springboard").buttons["Allow"]
        if answer.waitForExistence(timeout:8) {answer.tap();note("allowed notifications");Thread.sleep(forTimeInterval:1)}
    }
    func test1Editor() {
        launch("editor")
        has("matches",wait:90)
        let row=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH '32-bit' AND label CONTAINS '12,450'")).firstMatch
        if row.waitForExistence(timeout:10) {row.tap()} else {note("MISSING value row")}
        Thread.sleep(forTimeInterval:1.5)
        app.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:8)+"99999\n")
        shot("62-changed");has("Was 12,450")
        tap("Undo");tap("Redo");has("Was 12,450")
        tap("Save");shot("63-saved",after:3)
        tap("Close",wait:4);_=starts("‹",wait:1);shot("64-back",after:4)
    }
    var kingdom:XCUIElement {poster("Kingdom Come: Deliverance II")}
    func poster(_ name:String)->XCUIElement {app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@ AND label CONTAINS 'version'",name+",")).firstMatch}
    func hold(_ one:XCUIElement,_ name:String) {
        guard one.waitForExistence(timeout:20) else{note("MISSING to hold "+name);return}
        one.press(forDuration:1.2);note("held "+name);Thread.sleep(forTimeInterval:1.5)
    }
    func text(_ words:String)->XCUIElement {app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@",words)).firstMatch}
    /// The game on the first page, not the same words in the bar.
    func openKingdom() {
        let one=kingdom
        if one.waitForExistence(timeout:20) {one.tap();note("opened Kingdom Come")} else {note("MISSING Kingdom Come")}
        Thread.sleep(forTimeInterval:2)
    }
    func test2GameMenus() {
        launch("covers")
        has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8)
        hold(kingdom,"Kingdom Come");shot("10-covermenu");has("Show in Files");away()
        openKingdom();shot("11-game",after:1)
        dots("Trosky region, day 12");more();shot("12-savemenu");has("Show in Files");tap("Details",wait:5);shot("13-details",after:6);has("Account ID");tap("Close",wait:10)
        tap("Manage",wait:8);shot("14-gamemenu",after:1);has("Show in Files");away();tap("Select",wait:5);shot("15-select",after:2);tap("Done",wait:5)
        dots("Trosky region, day 12");tap("Export",wait:5);shot("16-export",after:8)
    }
    /// The top of a game's page: the same buttons as on the first page.
    func testGameTop() {
        launch("game",["-otherFolder"])
        has("Trosky region",wait:90);Thread.sleep(forTimeInterval:8);shot("a0-game")
        for name in ["Games","PS5 ready","Get Saves","Region / Re-sign","Activity","Settings","Manage","Upload to PS5","Select"] {has(name,wait:3)}
        tap("Manage",wait:8);shot("a1-manage",after:1);has("Decrypt All",wait:4);has("Delete Game",wait:4);away()
        tap("Get Saves",wait:8);shot("a2-get",after:1);has("Import from PS5",wait:4);away()
        tap("Region / Re-sign",wait:8);shot("a3-swap",after:1);has("Change Region",wait:4);away()
        _=starts("PS5 ready",wait:8);shot("a4-dashboard",after:3);has("Workers online",wait:6)
        app.coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.8)).tap();Thread.sleep(forTimeInterval:2);hasNot("Workers online")
        tap("Select",wait:8);shot("a5-select",after:2);has("Select All",wait:4);tap("Done",wait:8);has("Manage",wait:5)
        dots("Trosky region, day 12");more();tap("Details",wait:8);shot("a6-details",after:3);has("PPSA20539",wait:3);tap("Close",wait:8)
        tap("Settings",wait:8);shot("a7-settings",after:3);has("My PS5",wait:5)
        launch("covers");has("Kingdom Come",wait:60);shot("a8-games",after:8);tap("Get Saves",wait:8);shot("a9-get",after:1);away();tap("Activity",wait:8);shot("b0-activity",after:2);tap("Games",wait:8);has("Last Saved",wait:8)
        pictures(["game"],["-light"],"l")
    }
    func test3Dashboard() {
        launch("covers")
        has("Kingdom Come",wait:90)
        _=starts("PS5 ready");shot("20-dashboard",after:4);has("Workers online")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.8)).tap();Thread.sleep(forTimeInterval:2);hasNot("Workers online");shot("21-closed")
        tap("Get Saves",wait:6);shot("23-getmenu",after:1);has("Import");away()
    }
    /// The upload asks which version, and an edited save can go as it was.
    func testVersion() {
        launch("game")
        has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8)
        _=starts("Upload to PS5",wait:8);shot("80-ask",after:3);has("Which Version?");has("Pick a version first")
        _=starts("Yesterday",wait:8);shot("81-earlier",after:2);has("This is an earlier copy")
        _=starts("Change",wait:6);Thread.sleep(forTimeInterval:1)
        let now=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Today' AND label CONTAINS 'edited'"))
        if let one=now.allElementsBoundByIndex.last {one.tap();note("tapped the newest")} else {note("MISSING newest")}
        shot("82-newest",after:2);has("Edited")
        hasNot("Earlier Copies ");_=starts("Change",wait:6);shot("82b-changing",after:2)
        if let one=now.allElementsBoundByIndex.last {one.tap()}
        _=starts("Original",wait:8);shot("83-original",after:2);has("Original")
        tap("Close",wait:6);Thread.sleep(forTimeInterval:2);hasNot("Which Version?")
        dots("Trosky region, day 12");more();shot("84-savemenu");hasNot("Send Original");away()
    }
    func testWork() {
        launch("work")
        has("Decrypting 4 Saves",wait:90);shot("85-work",after:2)
        tap("Details",wait:6);shot("86-details",after:2);tap("Stop",wait:6);shot("87-stopask",after:2);has("Stop Decrypting?");tap("Cancel",wait:6);Thread.sleep(forTimeInterval:1)
        tap("Hide",wait:6);Thread.sleep(forTimeInterval:2);hasNot("Decrypting 4 Saves");shot("88-bar")
        _=starts("Decrypting ·");has("Decrypting 4 Saves",wait:20);shot("89-again",after:2)
    }
    func testPaused() {
        launch("paused")
        has("1 save to decrypt",wait:90);shot("8a-paused",after:3)
        tap("Cancel",wait:8);shot("8c-cancelled",after:4);hasNot("1 save to decrypt")
    }
    /// The PS5 copies saves. Everything else has to go on.
    func test4MeanwhileCopying() {
        launch("bar")
        has("Importing from your PS5",wait:90);shot("30-bar",after:3)
        _=starts("Importing from your PS5");shot("31-window",after:2);has("Importing Your Saves")
        tap("Hide",wait:6);Thread.sleep(forTimeInterval:1);hasNot("Importing Your Saves");has("Importing from your PS5")
        openKingdom();has("Trosky region, day 12")
        dots("Playline 3");shot("32-locked")
        app.buttons.matching(NSPredicate(format:"label == 'Decrypt'")).firstMatch.tap();allow();shot("35-waiting",after:4);has("Starts when your PS5 is done")
        _=starts("Importing from your PS5");tap("Details",wait:5);shot("36-details",after:1)
        tap("Close",wait:6);Thread.sleep(forTimeInterval:1);has("Importing from your PS5")
        _=starts("Importing from your PS5");tap("Stop",wait:6);shot("37-stopask",after:1)
    }
    func test5Pick() {
        launch("pick")
        has("Pick Your Games",wait:90);Thread.sleep(forTimeInterval:3);shot("40-pick");has("Tick the games you want")
        _=starts("Last Copied");shot("41-bycopied",after:1)
        tap("Covers",wait:5);shot("42-covers",after:3);tap("List",wait:5)
        tap("Close",0,wait:5);Thread.sleep(forTimeInterval:1);shot("45-hidden");has("Pick your games")
        _=starts("Pick your games");tap("Search",wait:3);tapWide("Disconnect");shot("46-finishask",after:1);has("Disconnect from PS5?")
        answer("Disconnect",wait:5);shot("47-closing",after:2);has("Your PS5 is restarting")
    }
    func test6Arrived() {
        launch("arrived")
        has("Saves Imported",wait:90);shot("50-arrived",after:3)
        _=starts("Decrypt 1 Save");allow();shot("51-after",after:6)
    }
    func test7Settings() {
        launch("covers")
        has("Kingdom Come",wait:90)
        tap("Settings");shot("90-settings",after:2)
        for (index,page) in ["GarlicSaves","PSN Accounts","My PS5","Storage","Background Work","About","Appearance"].enumerated() {
            _=starts(page,wait:8);shot(String(format:"%02d-set",91+index),after:2)
        }
        tap("Teal icon",wait:8);shot("a1-iconasked",after:4)
        if app.alerts.count>0 {note("alert "+app.alerts.firstMatch.label);app.alerts.buttons.firstMatch.tap()}
        let board=XCUIApplication(bundleIdentifier:"com.apple.springboard")
        if board.alerts.count>0 {note("system alert "+board.alerts.firstMatch.label);board.alerts.buttons.firstMatch.tap()}
        shot("a2-iconset",after:2)
        _=starts("PSN Accounts",wait:8);_=starts("Add an Account",wait:8);shot("a3-addaccount",after:2)
        tap("Cancel",wait:4)
    }
    func test9Chain() {
        launch("steps")
        has("Ready, Now Your PS5",wait:90);shot("c0-steps",after:2)
        tap("Hide",wait:6);Thread.sleep(forTimeInterval:1);has("Waiting for your PS5");shot("c1-bar")
        _=starts("Waiting for your PS5");has("Ready, Now Your PS5")
        tap("Close",wait:6);Thread.sleep(forTimeInterval:1);has("Waiting for your PS5")
        tap("Get Saves",wait:6);shot("c2-get",after:2)
    }
    /// Saves arrived, nothing was decrypted, and the person wants more.
    func testLater() {
        launch("arrived")
        has("Saves Imported",wait:90)
        tap("Later",wait:8);shot("d9-later",after:5);hasNot("Saves Arrived")
        tap("Get Saves",wait:8);shot("d8-menu",after:4);_=starts("Import from PS5",wait:30);shot("d0-again",after:3);has("Get Saves from PS5");has("Connect");hasNot("Saves Arrived")
        tap("Close",wait:8)
    }
    func testArrivedClosed() {
        launch("arrived")
        has("Saves Imported",wait:90)
        tap("Close",wait:8);shot("d1-bar",after:4);has("saves arrived")
        tap("Get Saves",wait:8);Thread.sleep(forTimeInterval:3);_=starts("Import from PS5",wait:30);shot("d2-again",after:3);has("Connect")
    }
    func testIcon() {
        launch("icons")
        has("Chill Onion",wait:90);Thread.sleep(forTimeInterval:3)
        _=starts("Chill Onion",wait:8);shot("d3-icon",after:4)
        try? Data().write(to:Self.folder.appendingPathComponent("sample-now"));Thread.sleep(forTimeInterval:20)
        // The question belongs to the system, so press where it stands, without asking the app.
        XCUIApplication(bundleIdentifier:"com.apple.springboard").coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.57)).tap()
        shot("d4-icon",after:4);shot("d5-icon",after:10)
        try? Data().write(to:Self.folder.appendingPathComponent("sample-now"));Thread.sleep(forTimeInterval:20)
        tap("Games",wait:20);has("Kingdom Come",wait:20);shot("d6-games")
    }
    /// Decrypting that is asked for while the PS5 copies has to wait and then start.
    func testWaits() {
        launch("bar")
        has("Importing from your PS5",wait:90);Thread.sleep(forTimeInterval:3)
        openKingdom();_=starts("More for Playline 3",wait:8)
        tap("Decrypt",wait:8);allow();shot("e0-waits",after:2);tap("Activity",wait:6);has("After the import",wait:10);shot("e0b-next",after:1);away()
    }
    // MARK: All the way

    /// The button in the window, which is wider than the one on the page behind it.
    func tapWide(_ label:String,last:Bool=false) {
        let any=app.buttons.matching(NSPredicate(format:"label == %@",label));_=any.firstMatch.waitForExistence(timeout:20)
        let all=any.allElementsBoundByIndex.filter{$0.frame.real}
        guard let one=last ? all.last(where:{$0.isHittable}) ?? all.last : all.max(by:{$0.frame.width<$1.frame.width}) else{note("MISSING wide "+label);return}
        note("wide \(label) \(Int(one.frame.width)) of \(all.count), can be pressed: \(one.isEnabled)");one.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
    }
    /// Waits for something to be written into the notes by the PS5 inside the app.
    func heard(_ words:String,wait:Double=60) {
        let url=Self.folder.appendingPathComponent("notes.txt"),end=Date().addingTimeInterval(wait)
        while Date()<end {
            if let text=try? String(contentsOf:url,encoding:.utf8),text.contains(words) {note("ok heard "+words);return}
            Thread.sleep(forTimeInterval:1)
        }
        note("NOT HEARD "+words)
    }
    /// The folder of the app in the simulator, as the Files app shows it.
    func documents()->URL? {
        let id=ProcessInfo.processInfo.environment["SIMULATOR_UDID"] ?? "",fm=FileManager.default
        let home=ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] ?? "/Users/runner"
        let root=URL(fileURLWithPath:home+"/Library/Developer/CoreSimulator/Devices/\(id)/data/Containers/Data/Application")
        let all=(try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? []
        return all.map{$0.appendingPathComponent("Documents")}.first{fm.fileExists(atPath:$0.appendingPathComponent("Decrypted").path)}
    }
    func files(_ below:String)->[String] {
        guard let root=documents()?.appendingPathComponent(below) else{note("NO DOCUMENTS");return []}
        let all=(FileManager.default.enumerator(atPath:root.path)?.allObjects as? [String]) ?? []
        return all.filter{var folder:ObjCBool=false;return FileManager.default.fileExists(atPath:root.appendingPathComponent($0).path,isDirectory:&folder) && !folder.boolValue}.sorted()
    }
    /// From the PS5 to the iPad, through GarlicSaves, changed, and back. Everything but the PS5 and the server is the real app.
    func testChain() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:90);shot("f0-start",after:3);_=starts("Import from PS5",wait:30);shot("f1-get",after:3)
        tap("Connect",wait:20);has("Pick Your Games",wait:60);shot("f2-pick",after:2)
        _=starts("PPSA12345",wait:10);shot("f3-picked",after:1)
        let gets=app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}
        if let one=gets.last {one.tap();note("asked for the game")} else {note("MISSING Get Saves in the window")}
        shot("f4-copying",after:1);has("PPSA99999",wait:60);Thread.sleep(forTimeInterval:3);shot("f5-more")
        leavePS5();has("Saves Imported",wait:60);shot("f6-arrived",after:2)
        note("files "+files("Downloads").joined(separator:", "))
        tap("All",wait:10);_=starts("Decrypt 3 Saves",wait:20);allow();shot("f7-decrypting",after:3)
        has("Decrypt finished",wait:60);shot("f8-decrypted",after:2)
        note("files "+files("Decrypted").joined(separator:", "))
        // Somebody changes a save in the Files app.
        if let root=documents()?.appendingPathComponent("Decrypted"),let name=files("Decrypted").first(where:{$0.contains("sdimg_playline0") && $0.hasSuffix("slot.bin")}) {
            let url=root.appendingPathComponent(name)
            if var bytes=try? Data(contentsOf:url),let place=bytes.range(of:Data([0xA2,0x30,0,0])) {
                bytes.replaceSubrange(place,with:Data([0x9F,0x86,0x01,0x00]));do {try bytes.write(to:url);note("ok changed "+name)} catch {note("CANNOT CHANGE \(error)")}
            } else {note("NO VALUE in "+name)}
        } else {note("NO SAVE to change")}
        XCUIDevice.shared.press(.home);Thread.sleep(forTimeInterval:3);app.activate();Thread.sleep(forTimeInterval:6)
        shot("f9-back");_=starts("PPSA12345",wait:10);shot("g0-game",after:3)
        tap("Upload to PS5",wait:10);shot("g1-upload",after:4);has("Edited",wait:10)
        tapWide("Upload to PS5");shot("g2-encrypting",after:3);shot("g2b-later",after:6);shot("g2c-later",after:6)
        has("Your Saves Are on Your PS5",wait:90);shot("g3-sent",after:1)
        heard("said goodbye: 0");heard("got sdimg_playline0 12000000 bytes, changed",wait:3);heard("got sdimg_playline1 3000000 bytes, untouched",wait:3);heard("got sdimg_settings 1000000 bytes, untouched",wait:3)
        tap("Done",wait:8);shot("g4-after",after:3)
        note("files "+files("Encrypted").joined(separator:", "))
        // Everything is still there after a new start.
        launch("covers",["-chain","-keep"]);_=starts("PPSA12345",wait:60);shot("g5-again",after:3);has("Encrypted",wait:3)
        // A folder deleted in the Files app goes from the app, too.
        if let root=documents()?.appendingPathComponent("Decrypted"),let name=files("Decrypted").first(where:{$0.contains("sdimg_playline1")}) {
            var url=root.appendingPathComponent(name);while !url.lastPathComponent.contains("sdimg_playline1") && url.path.count>root.path.count {url.deleteLastPathComponent()}
            do {try FileManager.default.removeItem(at:url);note("deleted "+url.lastPathComponent)} catch {note("CANNOT DELETE \(error)")}
        }
        XCUIDevice.shared.press(.home);Thread.sleep(forTimeInterval:3);app.activate();Thread.sleep(forTimeInterval:8);shot("g6-deleted");has("Encrypted",wait:10)
        tap("Games",wait:8);shot("g6b-games",after:3);has("Last Saved",wait:5)
        tap("Settings",wait:8);_=starts("Storage",wait:8);shot("g8-storage",after:4)
    }
    /// The button in the window, and then the question.
    func leavePS5() {
        tapWide("Disconnect",last:true);has("Disconnect from PS5?",wait:8);answer("Disconnect",wait:8)
    }
    /// Gets the made-up game and decrypts all of it.
    func getAll(_ shots:String) {
        _=starts("Import from PS5",wait:30);tap("Connect",wait:20);has("Pick Your Games",wait:60)
        let games=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH 'PPSA12345'"));_=games.firstMatch.waitForExistence(timeout:15)
        let front=games.allElementsBoundByIndex.filter{$0.frame.real};note("\(front.count) times PPSA12345");front.last?.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();Thread.sleep(forTimeInterval:1)
        let gets=app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}
        gets.last?.tap();has("PPSA99999",wait:60);Thread.sleep(forTimeInterval:3)
        leavePS5();has("Saves Imported",wait:60)
        tap("All",wait:10);_=starts("Decrypt 3 Saves",wait:20);allow();shot(shots,after:2);has("Decrypt finished",wait:60)
    }
    func put(_ old:[UInt8],_ new:[UInt8]) {
        guard let root=documents()?.appendingPathComponent("Decrypted"),let name=files("Decrypted").first(where:{$0.contains("sdimg_playline0") && $0.hasSuffix("slot.bin")}) else{note("NO SAVE to change");return}
        let url=root.appendingPathComponent(name)
        guard var bytes=try? Data(contentsOf:url),let place=bytes.range(of:Data(old)) else{note("NO VALUE \(old) in "+name);return}
        bytes.replaceSubrange(place,with:Data(new));do {try bytes.write(to:url);note("ok changed to \(new)")} catch {note("CANNOT CHANGE \(error)")}
    }
    func holds(_ value:[UInt8]) {
        guard let root=documents()?.appendingPathComponent("Decrypted"),let name=files("Decrypted").first(where:{$0.contains("sdimg_playline0") && $0.hasSuffix("slot.bin")}),let bytes=try? Data(contentsOf:root.appendingPathComponent(name)) else{note("NO SAVE to read");return}
        note((bytes.range(of:Data(value)) != nil ? "ok holds " : "WRONG, does not hold ")+"\(value)")
    }
    func jobs(_ word:String)->Int {((try? String(contentsOf:Self.folder.appendingPathComponent("server.txt"),encoding:.utf8)) ?? "").components(separatedBy:word).count-1}
    func leave() {XCUIDevice.shared.press(.home);Thread.sleep(forTimeInterval:3);app.activate();Thread.sleep(forTimeInterval:6)}
    /// Backup / Restore, behind Manage.
    func openBackups() {_=starts("Manage",wait:8);tap("Backup / Restore",wait:6);has("Go back to an earlier moment of this game",wait:8);Thread.sleep(forTimeInterval:1)}
    /// The folders of the backups, each with the saves in it.
    /// Not those of an earlier test in the same simulator.
    static var before:Set<String>=[]
    func kept()->[String] {Array(Set(files("Backups").compactMap {path in let parts=path.split(separator:"/");return parts.count>2 ? parts[1]+"/"+parts[2] : nil}).subtracting(Self.before)).sorted()}
    /// Restore in one of the rows, from the top, and the question.
    func restore(_ row:Int,_ question:String,_ name:String,_ button:String="Restore 3 Saves") {
        let all=flat().filter{$0.elementType == .button && $0.label=="Restore" && $0.frame.real}.map(\.frame).sorted{$0.midY<$1.midY}
        guard all.indices.contains(row) else{note("NO RESTORE \(row) of \(all.count)");return}
        press(at:CGPoint(x:all[row].midX,y:all[row].midY));has(question,wait:8);shot(name,after:1);tap(button,wait:5)
        let end=Date().addingTimeInterval(30);while Date()<end,flat().contains(where:{$0.label.contains("Go back to an earlier moment")}) {Thread.sleep(forTimeInterval:0.5)}
        Thread.sleep(forTimeInterval:2)
    }
    func answer(_ word:String) {
        answer(word,wait:8)
        Thread.sleep(forTimeInterval:2)
    }
    /// How long the pretend storage takes for a part.
    func hold(_ seconds:Double) {tell(seconds,"hold")}
    func tell(_ seconds:Double,_ what:String) {
        var ask=URLRequest(url:URL(string:"http://127.0.0.1:8099/test/"+what)!);ask.httpMethod="POST";ask.setValue("x",forHTTPHeaderField:"X-Worker-Key");ask.httpBody=Data("\(seconds)".utf8)
        let over=expectation(description:"hold");URLSession.shared.dataTask(with:ask) {_,_,_ in over.fulfill()}.resume();wait(for:[over],timeout:20)
    }
    func server(_ words:String,_ times:Int?=nil,wait:Double=5) {
        let end=Date().addingTimeInterval(wait);while jobs(words)<(times ?? 1),Date()<end {Thread.sleep(forTimeInterval:0.5)}
        let count=jobs(words);note((times==nil ? count>0 : count==times!) ? "ok server: "+words : "WRONG server \(count) times: "+words)
    }
    // MARK: 1.3

    /// The account the pretend GarlicSaves talks about. `used` is nil when the plan has no cloud.
    func plan(_ kind:String?,days:Double=0,more:String="",used:Double?=nil,closed:Bool=false) {
        let end=ISO8601DateFormatter().string(from:Date().addingTimeInterval(days*86_400))
        let account=kind.map{"{\"username\":\"tester\",\"supporter\":\(days>0),\"subscription_type\":\"\($0)\",\"supporter_until\":\"\(end)\"\(more.replacingOccurrences(of:"END",with:end))}"} ?? "{\"username\":\"tester\",\"supporter\":false}"
        var ask=URLRequest(url:URL(string:"http://127.0.0.1:8099/test/plan")!);ask.httpMethod="POST";ask.setValue("x",forHTTPHeaderField:"X-Worker-Key")
        ask.httpBody=Data("{\"account\":\(account),\"used\":\(used.map{String(Int($0))} ?? "null"),\"closed\":\(closed)}".utf8)
        let over=expectation(description:"plan");URLSession.shared.dataTask(with:ask) {_,_,_ in over.fulfill()}.resume();wait(for:[over],timeout:20)
    }
    /// The page of the account with every kind of plan, the PS5 status, and signing out.
    func testPlans() {
        plan("supporter",days:27.2,used:6_200_000_000);launch("garlic")
        for one in ["28 days left","Supporter, no automatic renewal","18.8 GB left","25% of 25 GB used","1 backup, 6.2 GB","Renew Priority","View plans and pricing"] {has(one,wait:one=="28 days left" ? 90 : 10)}
        hasNot("Sign In Again");hasNot("Your Page at GarlicSaves");shot("b1-supporter")
        plan("monthly",days:11.5,more:",\"auto_renew\":true,\"next_renewal\":\"END\"",used:22_000_000_000);launch("garlic")
        for one in ["Renews in 12 days","Monthly, renews automatically","3 GB left","88% of 25 GB used","Manage Priority"] {has(one,wait:one.hasPrefix("Renews") ? 60 : 10)};shot("b2-monthly")
        plan("one_time",days:2.5);launch("garlic");for one in ["3 days left","30-day pass, no automatic renewal","Not included in this plan"] {has(one,wait:one=="3 days left" ? 60 : 15)};shot("b3-short")
        plan("supporter",days:-3);launch("garlic");has("Ended",wait:60);has("Saves are processed in the free queue");hasNot("Cloud Space");shot("b4-ended")
        // A new plan with a cloud shows it at once, and not only a day later.
        plan("supporter",days:120,used:25_000_000_000);leave();has("120 days left",wait:30);has("No space left",wait:15);shot("b5-new")
        tap("Sign Out",wait:8);two("Sign Out?","Sign Out","b6-ask");has("Not Signed In",wait:10);hasNot("Priority plan");has("Sign In");shot("b7-out")
        plan("supporter",days:27.2,used:6_200_000_000);launch("dashboard");has("28 days left, cloud 25% used",wait:60);shot("b8-status");_=starts("GarlicSaves",wait:6);has("Renew Priority",wait:10);shot("b9-there")
        // Without Priority, a closed queue is the only thing that stops an import.
        plan(nil,closed:true);launch("covers",["-chain"]);tap("Get Saves",wait:90);_=starts("Import from PS5",wait:30);has("has closed its free queue",wait:30);has("Get Priority",wait:5);shot("c1-closed")
        plan(nil);launch("garlic");has("None",wait:60);has("Get Priority",wait:5);shot("c2-none")
        plan("supporter",days:1000,used:0)
    }
    /// Everything about the look is on one page.
    func testAppearance() {
        launch("settings");has("Mode",wait:90);for one in ["Theme","App Icon","Text Size","Game Covers","Refresh Covers","Display"] {has(one,wait:5)};shot("d1-page")
        tap("White theme",wait:8);has("White",wait:5);shot("d2-white");tap("Gold theme",wait:8);shot("d3-back")
        tap("Neon theme",wait:8);shot("d4-neon");tap("Purple theme",wait:8);shot("d5-purple")
        tap("Custom Theme",wait:8);has("Icons, links and selected items",wait:8);shot("d6-custom");app.navigationBars.buttons.firstMatch.tap();has("Refresh Covers",wait:8)
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition:1);has("+3",wait:5);shot("d7-large");app.sliders.firstMatch.adjust(toNormalizedSliderPosition:0.4);shot("d8-size")
        tap("Gold theme",wait:8);tap("Teal icon",wait:8);Thread.sleep(forTimeInterval:3)
        let board=XCUIApplication(bundleIdentifier:"com.apple.springboard");if board.alerts.count>0 {note("ok system alert "+board.alerts.firstMatch.label);board.alerts.buttons.firstMatch.tap()}
        has("Teal",wait:5);shot("d9-icon")
        launch("settings",["-narrow"]);has("Mode",wait:60);shot("e1-narrow")
    }
    /// The PS5 also wants its console settings: the upload stops, says why, and works the next time.
    func testConsoleSettings() {
        foreign("f1-game",more:["-consoleSettings"]);tap("Upload to PS5",wait:8);has("your own saves of this game",wait:10);tapWide("Upload to PS5")
        has("The upload was stopped",wait:120);has("select only Saved Data",wait:5);has("Nothing was sent",wait:3);heard("ok got no console settings",wait:10);shot("f2-stopped")
        tapWide("Upload to PS5");has("Your Saves Are on Your PS5",wait:260);shot("f3-sent",after:1);heard("said goodbye: 0",wait:5)
    }

    /// What the cloud window changes is right on the page of the account at once.
    func testCloudSpace() {
        launch("covers",["-chain"]);tap("Get Saves",wait:90);Thread.sleep(forTimeInterval:3);_=starts("Import from Cloud",wait:8);has("1 backup",wait:30);shot("g1-one")
        tapWide("Import");has("Imported from Cloud",wait:90);tap("Close",wait:5);Thread.sleep(forTimeInterval:2)
        tap("Get Saves",wait:8);Thread.sleep(forTimeInterval:3);_=starts("Import from Cloud",wait:8);has("1 backup",wait:30)
        tapWide("Delete");two("Delete This Cloud Backup?","Delete","g2-ask");server("cloud delete",1,wait:15);Thread.sleep(forTimeInterval:2);shot("g3-none");tap("Close",wait:5)
        tap("Settings",wait:8);_=starts("GarlicSaves",wait:8);has("25 GB left",wait:15);has("Less than 1% of 25 GB used",wait:5);shot("g4-space")
    }

    /// The question in front has two buttons.
    func two(_ title:String,_ button:String,_ name:String?=nil) {has(title,wait:10);if let name {shot(name,after:0.7)};answer(button)}
    /// Back up to the cloud, stop it, back up again, import it as a version of its own, and delete it.
    func testCloud() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:90);_=starts("Import from PS5",wait:30);tap("Connect",wait:20);has("Pick Your Games",wait:60)
        let games=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH 'PPSA12345'"));_=games.firstMatch.waitForExistence(timeout:15)
        games.allElementsBoundByIndex.filter{$0.frame.real}.last?.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();Thread.sleep(forTimeInterval:1)
        app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}.last?.tap()
        has("PPSA99999",wait:60);Thread.sleep(forTimeInterval:2);tap("Close",wait:8)
        tap("Show",wait:8);tapWide("Disconnect",last:true);two("Disconnect from PS5?","Disconnect","o0-ask");Thread.sleep(forTimeInterval:6)
        _=starts("PPSA12345",wait:15);_=starts("Manage",wait:8);tap("Backup / Restore",wait:6);tap("In the Cloud",wait:8);has("Versions on This iPad",wait:8);has("There is no backup of this game yet",wait:15);shot("o1-tab")
        hold(25);tap("Back Up to Cloud",wait:6);two("Back Up to Cloud?","Back Up","o2-ask");has("Backing Up to Cloud",wait:15);has("Uploading to GarlicSaves",wait:20);shot("o3-moving",after:4)
        tap("Hide",wait:5);shot("o4-bar",after:1.5);tap("Activity",wait:6);has("Backing up ",wait:6);shot("o5-activity",after:1);away()
        tap("Stop Backing Up",wait:8);server("cloud delete",1,wait:15);hasNot("Backing up to cloud")
        hold(0.8);_=starts("Manage",wait:8);tap("Backup / Restore",wait:6);tap("In the Cloud",wait:8);tap("Back Up to Cloud",wait:6);two("Back Up to Cloud?","Back Up")
        has("Backed Up to Cloud",wait:60);shot("o6-done",after:1);server("cloud has good PPSA12345");server("refused once",1)
        tap("Done",wait:5);Thread.sleep(forTimeInterval:1);_=starts("Manage",wait:8);tap("Backup / Restore",wait:6);tap("In the Cloud",wait:8);has("Original from PS5, 3 saves",wait:15);has("Backed Up",wait:3);shot("o7-there",after:1);tap("Close",wait:5)
        tap("Games",wait:6);tap("Get Saves",wait:6);shot("o8-menu",after:0.7);_=starts("Import from Cloud",wait:5);has("2 backups",wait:20);hasNot("CUSA");shot("o9-tree",after:1.5)
        hold(2);tapWide("Import");has("Importing from Cloud",wait:15);shot("p1-coming",after:2);has("Imported from Cloud",wait:60);shot("p2-came",after:1);tap("Show the Game",wait:5);has("PPSA12345",wait:10);shot("p3-game",after:2)
        // The newest date is open, and the older one opens with a tap.
        let old=NSPredicate(format:"label BEGINSWITH 'Today' AND label CONTAINS '3 saves' AND NOT label CONTAINS 'Cloud'")
        func rows()->Int {flat().filter{$0.label.hasPrefix("playline") || $0.label.contains("Encrypted")}.count}
        let before=rows();if let date=flat().first(where:{old.evaluate(with:["label":$0.label]) && $0.frame.real && $0.frame.height<90}) {
            press(at:CGPoint(x:date.frame.midX,y:date.frame.midY));Thread.sleep(forTimeInterval:1);let after=rows();note(after>before ? "ok the date opened, \(before) and \(after)" : "WRONG date \(before) and \(after)");shot("p3-open",after:1)
        } else {note("NO CLOSED DATE \(flat().filter{$0.label.hasPrefix("Today")}.map(\.label))")}
        tap("Select",wait:6);shot("p3-select",after:1);tap("Done",wait:5)
        note(files("Downloads").filter{$0.contains("sdimg_playline0")}.count==2 ? "ok two versions" : "WRONG \(files("Downloads"))")
        tap("Games",wait:6);tap("Get Saves",wait:6);_=starts("Import from Cloud",wait:5);has("2 backups",wait:20);_=starts("God of War",wait:5);shot("p4-other",after:1);tapWide("Import")
        has("Imported from Cloud",wait:60);tap("Close",wait:5);Thread.sleep(forTimeInterval:1);shot("p5-other",after:1)
        tap("Get Saves",wait:6);_=starts("Import from Cloud",wait:5);has("2 backups",wait:20);tapWide("Delete");two("Delete This Cloud Backup?","Delete","p6-delete");has("1 backup, ",wait:10);server("cloud delete",2);shot("p7-less",after:1)
        note(temporary().isEmpty ? "ok no temporary files" : "LEFT \(temporary())");note(jobs("WRONG")==0 ? "ok nothing wrong on the server" : "WRONG on the server")
    }
    /// Edits are encrypted on the way, and the app goes to sleep in the middle.
    func testCloudEdits() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:90);getAll("q0-decrypting");put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        _=starts("PPSA12345",wait:10);has(" files",wait:10);shot("q1-files",after:1);_=starts("Manage",wait:8);tap("Backup / Restore",wait:6);shot("q2-pad",after:1);tap("In the Cloud",wait:8)
        hold(4);tap("Back Up to Cloud",wait:6);has("With Your Edits",wait:10);has("without your edits",wait:3);shot("q3-ask",after:0.7);answer("With Your Edits")
        has("Keep the app open until the upload starts",wait:10);shot("q4-preparing",after:1);has("You can use other apps",wait:120);shot("q5-moving",after:1)
        XCUIDevice.shared.press(.home);server("cloud has good PPSA12345",wait:90);shot("q6-asleep");app.activate();has("Backed Up to Cloud",wait:30);shot("q7-done",after:1);tap("Done",wait:5)
        server("-edited-3-saves.gsbackup");hasNot("Encrypting Is Done");_=starts("Manage",wait:8);tap("Backup / Restore",wait:6);tap("In the Cloud",wait:8);has("With your edits, 3 saves",wait:15);shot("q8-there",after:1)
        // It comes back, and goes to the PS5 without having been decrypted here.
        hold(0.6);tapWide("Import",last:true);has("Imported from Cloud",wait:60);tap("Show the Game",wait:5);tap("Upload to PS5",wait:10);Thread.sleep(forTimeInterval:3);shot("s1-which");_=starts("Change",wait:3)
        if let row=app.buttons.matching(NSPredicate(format:"label CONTAINS 'From Cloud'")).allElementsBoundByIndex.last(where:{$0.frame.real}) {row.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()} else {note("NO CLOUD ROW")};has("From Cloud",wait:3);shot("s2-cloud",after:1);has("This is a backup from the cloud",wait:5);has("Your PS5 is ready to receive these saves",wait:15)
        tapWide("Upload to PS5");has("Your Saves Are on Your PS5",wait:240);shot("s3-sent",after:1);heard("said goodbye: 0");heard("got sdimg_playline0 12000000 bytes",wait:3);heard("got sdimg_settings 1000000 bytes",wait:3);tap("Done",wait:5)
        note(temporary().isEmpty ? "ok no temporary files" : "LEFT \(temporary())");note(jobs("WRONG")==0 ? "ok nothing wrong on the server" : "WRONG on the server")
    }
    /// The code on the TV, and a new file in a save.
    func testSmallThings() {
        launch("setup");has("Check My Setup",wait:90);has("Explain",wait:20);shot("r1-setup",after:4)
        let field=app.textFields["Error code on your PS5"].firstMatch;field.tap();field.typeText("ce1082551");shot("r2-typed",after:1);tap("Explain",wait:5);shot("r3-page",after:6);app.terminate()
        launch("game");has(" files",wait:90);has("Add File",wait:10);shot("r4-game",after:2);tap("Add File",wait:5);shot("r5-picker",after:5)
    }
    /// Edits get a backup of the whole game, it comes back, and what the PS5 did not change is not decrypted twice.
    func testBackups() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:90);getAll("m0-decrypting");Self.before=[];Self.before=Set(kept())
        put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        _=starts("PPSA12345",wait:10);tap("Upload to PS5",wait:10);Thread.sleep(forTimeInterval:8);shot("m1-upload");has("Your PS5 is ready to receive these saves",wait:15)
        tapWide("Upload to PS5");has("Your PS5 chose this iPad already",wait:10);shot("m2-encrypting",after:0.5);has("Your Saves Are on Your PS5",wait:240)
        heard("looks around: found the iPad",wait:3);heard("said goodbye: 0");heard("got sdimg_playline0 12000000 bytes, changed",wait:3)
        tap("Done",wait:8);note("backups "+kept().joined(separator:", "));note(kept().count==1 ? "ok only the edited save" : "WRONG \(kept().count) saves in backups")
        put([0x9F,0x86,0x01,0],[1,2,3,4]);leave()
        openBackups();shot("m3-window");has("Original from PS5",wait:5);has("Made before an upload, your edits in 1 save",wait:3);has("3 saves, your edits in 1 of them",wait:3)
        tap("Back Up",wait:5);has("Backed Up",wait:15);has("Made by you, your edits in 1 save",wait:5);shot("m4-made",after:1);note("backups \(kept().count)")
        // The one from before the upload. What is there now has a backup already, so it gets no second one.
        restore(1,"Saves without a tick stay as they are now","m5-ask");holds([0x9F,0x86,0x01,0]);shot("m6-restored");note(kept().count==2 ? "ok no second one of the same" : "WRONG \(kept().count) backups")
        Thread.sleep(forTimeInterval:1);openBackups();hasNot("Made before a restore");tap("Close",wait:5)
        // From the menu of one save, only that one is ticked.
        menu(0);shot("m6b-menu");tap("Restore",wait:5);has("Go back to an earlier moment",wait:8);restore(0,"Go Back to ","m7-one","Restore 1 Save");holds([1,2,3,4])
        openBackups();restore(2,"Go Back to the Original from PS5?","m8-ask");holds([0xA2,0x30,0,0]);note(kept().count==2 ? "ok still two" : "WRONG \(kept().count) backups")
        openBackups();has("3 saves, no edits",wait:6);shot("m9-plain")
        let dots=flat().filter{$0.elementType == .button && $0.label=="More" && $0.frame.real}.map(\.frame).max{$0.midY<$1.midY}
        if let dots {press(at:CGPoint(x:dots.midX,y:dots.midY));shot("n1-menu",after:1);tap("Delete",wait:5);has("Delete This Backup?",wait:5);answer("Delete");note(kept().count==1 ? "ok one backup less" : "WRONG \(kept().count) after deleting")} else {note("NO DOTS")}
        tap("Close",wait:6)
        // The same saves once more.
        let before=jobs("decrypt");tap("Games",wait:8);tap("Get Saves",wait:20);getAll("n2-again")
        note(jobs("decrypt")==before ? "ok nothing was sent again" : "SENT AGAIN \(before) then \(jobs("decrypt"))")
        // The older copy stays, because the backup needs it.
        tap("Show Game",wait:8);_=starts("Manage",wait:8);shot("n3-manage",after:1);tap("Delete",wait:4);shot("n3b-delete",after:1);tap("Cancel",wait:4)
        openBackups();shot("n4-two");has("Made by you",wait:3);tap("Close",wait:6)
        note("files "+files("Decrypted").joined(separator:", "))
        tap("Games",wait:8);tap("Settings",wait:8);_=starts("Storage",wait:8);shot("n5-storage",after:4);has("the last 10 of each game",wait:5)
    }
    /// Back to how a game came from the PS5. The edits get a backup before that.
    func testUntouched() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:120);getAll("u0-decrypting");Self.before=[];Self.before=Set(kept())
        put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:4)
        openBackups();shot("u1-window",after:1);note(kept().isEmpty ? "ok none yet" : "WRONG, there are some")
        restore(0,"Go Back to the Original from PS5?","u2-ask");holds([0xA2,0x30,0,0]);shot("u3-untouched");note("backups "+kept().joined(separator:", "))
        openBackups();has("Made before a restore, your edits in 1 save",wait:8);shot("u4-after",after:1)
        restore(0,"Go Back to ","u5-ask");holds([0x9F,0x86,0x01,0]);shot("u6-edits");note(kept().count==1 ? "ok one backup" : "WRONG \(kept().count) backups")
    }
    /// Ticking files, and saves next to them.
    func circle(_ words:String,files:Bool=false) {
        guard let row=bring(words,files:files) else{return}
        let y=row.midY,all=flat().filter{$0.elementType == .button && $0.frame.real && $0.frame.width<60 && abs($0.frame.midY-y)<16 && ($0.frame.midX>app.frame.width*0.33)==files}.map(\.frame)
        guard let one=all.min(by:{$0.midX<$1.midX}) else{note("NO CIRCLE at "+words);return}
        press(at:CGPoint(x:one.midX,y:one.midY));note("circle of "+words);Thread.sleep(forTimeInterval:1)
    }
    func testFiles() {
        launch("game");has("Kuttenberg, main quest",wait:120);Thread.sleep(forTimeInterval:6);dots("Trosky region, day 12")
        tap("Select",wait:5);has("Tap a circle to select, tap a save to see its files",wait:4);has("Tap the ones you want",wait:3);shot("q0-select")
        if let one=bring("autosave371.whs",files:true) {press(at:CGPoint(x:one.midX,y:one.midY));Thread.sleep(forTimeInterval:1)};has("1 file",wait:4);has("1 of ",wait:3)
        if let one=bring("autosave370.whs",files:true) {press(at:CGPoint(x:one.midX,y:one.midY));Thread.sleep(forTimeInterval:1)};has("2 files",wait:4);has("2 of ",wait:3);has("take whole saves only",wait:3);hasNot("Upload to PS5");shot("q1-two")
        // The name of a save only shows its files.
        dots("Kuttenberg, main quest");has("2 files",wait:4);hasNot("1 save");shot("q2-other")
        circle("Kuttenberg, main quest");has("1 save, 2 files",wait:4);has("All ",wait:3);shot("q3-mixed")
        dots("Trosky region, day 12");if let name=flat().filter({$0.label=="All Files" && $0.frame.real}).last {press(at:CGPoint(x:name.frame.midX,y:name.frame.midY));Thread.sleep(forTimeInterval:1)} else {note("NO CIRCLE before Name")}
        has("2 saves",wait:4);has("files selected",wait:3);has("Upload to PS5",wait:3);shot("q4-all")
        if let one=bring("autosave371.whs",files:true) {press(at:CGPoint(x:one.midX,y:one.midY));Thread.sleep(forTimeInterval:1)};has("1 save, ",wait:3);tap("Delete",wait:4);shot("q5-delete",after:1);has("Files?",wait:4);tap("Cancel",wait:4)
        tap("Select None",wait:2);tap("Done",wait:4);Thread.sleep(forTimeInterval:1)
        // What a search found.
        tap("Select",wait:5);let field=app.textFields["Search all files of this game"].firstMatch;field.tap();Thread.sleep(forTimeInterval:2);keyboard();app.typeText("autosave35\n");Thread.sleep(forTimeInterval:3)
        if let name=flat().filter({$0.label=="All Files" && $0.frame.real}).last {press(at:CGPoint(x:name.frame.midX,y:name.frame.midY));Thread.sleep(forTimeInterval:1)} else {note("NO CIRCLE before Name")}
        has("9 files",wait:4);shot("q6-found");tap("Delete",wait:4);has("Delete 9 Files?",wait:4);tap("Delete 9 Files",wait:4);Thread.sleep(forTimeInterval:6);shot("q7-deleted");has("Nothing selected",wait:4)
        // Half a screen: no second Select.
        launch("game",["-narrow"]);has("Kuttenberg, main quest",wait:90);Thread.sleep(forTimeInterval:5);tap("Select",wait:5);shot("q8-narrow",after:1)
        func words(_ text:String) {
            guard let one=flat().filter({$0.label.contains(text) && $0.frame.real && $0.frame.height<120 && ($0.elementType != .button || $0.frame.width>60)}).map(\.frame).last else{note("NOT ON SCREEN "+text);return}
            press(at:CGPoint(x:one.midX,y:one.midY));note("pressed "+text);Thread.sleep(forTimeInterval:2)
        }
        words("Trosky region, day 12");shot("q9-narrowfiles");has("Tap the ones you want",wait:4);words("autosave371.whs");has("1 of ",wait:4);shot("r0-narrowone");tap("Saves",wait:4);has("1 of ",wait:4);shot("r1-narrowsaves",after:1)
    }
    /// Only ticked saves go with their edits.
    func testFollow() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:120);getAll("v0-decrypting");Self.before=[];Self.before=Set(kept())
        put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:4);tap("Select",wait:5)
        let rows=flat().filter{$0.elementType == .button && $0.frame.real && $0.frame.width<60 && $0.frame.midX<self.app.frame.width*0.12 && ($0.label.contains("Day 12"))}.map(\.frame).sorted{$0.midY<$1.midY}
        note("\(rows.count) circles")
        for (n,row) in rows.enumerated() {
            press(at:CGPoint(x:row.midX,y:row.midY));Thread.sleep(forTimeInterval:1)
            note("circle \(n): "+flat().filter{$0.label.contains("with your edits") || $0.label.contains("as they came from")}.map(\.label).joined(separator:" | "));shot("v1-circle\(n)",after:0.3)
            press(at:CGPoint(x:row.midX,y:row.midY));Thread.sleep(forTimeInterval:1)
        }
        // The one without edits.
        for row in rows {
            press(at:CGPoint(x:row.midX,y:row.midY));Thread.sleep(forTimeInterval:1)
            if flat().contains(where:{$0.label.contains("as they came from your PS5")}) {note("ticked an unedited one");break}
            press(at:CGPoint(x:row.midX,y:row.midY));Thread.sleep(forTimeInterval:1)
        }
        tapWide("Upload to PS5");Thread.sleep(forTimeInterval:3);shot("v2-window");has("Goes as your PS5 made it",wait:6);tapWide("Upload to PS5")
        has("Your Saves Are on Your PS5",wait:240);shot("v3-sent",after:1);heard("said goodbye: 0");heard("got sdimg_playline0 12000000 bytes, untouched",wait:3)
        tap("Done",wait:8);holds([0x9F,0x86,0x01,0]);note("backups "+kept().joined(separator:", "));note(kept().count==1 ? "ok the edits have a backup" : "WRONG \(kept().count) backups")
    }
    /// The page that looks at everything a transfer needs.
    func testSetup() {
        launch("console")
        _=starts("Check My Setup",wait:90);shot("n1-checking",after:0.5);has("Check Again",wait:20);shot("n2-setup",after:12)
        launch("covers");has("Kingdom Come",wait:60);Thread.sleep(forTimeInterval:6)
        _=starts("PS5 ready",wait:8);has("Workers online",wait:6);tap("Check My Setup",wait:8);shot("n3-window",after:1.2);shot("n3b-window",after:0.6);has("home network",wait:20);shot("n4-window",after:12);hasNot("Workers online")
        tap("Done",wait:8);Thread.sleep(forTimeInterval:2);hasNot("home network");shot("n5-after")
    }
    /// One failed. The others can go on, and this one can be tried again.
    func testFailed() {
        launch("failed")
        has("GarlicSaves could not mount this save",wait:90);shot("h0-failed",after:2)
        tap("Try Again",wait:8);shot("h1-again",after:2);shot("h2-later",after:15)
    }
    // MARK: New in 0.9.3

    /// Ticking games on their posters, in both views, and what the bar says.
    func testSelect() {
        launch("covers");has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8);shot("s0-games")
        let before=kingdom.frame
        tap("Select",wait:8);shot("s1-select",after:2);has("Nothing selected",wait:4);has("Tick the games",wait:3)
        note(kingdom.frame==before ? "ok the posters stay where they are" : "MOVED \(before) to \(kingdom.frame)")
        kingdom.tap();Thread.sleep(forTimeInterval:1);has("1 game, 6 saves",wait:4);shot("s2-one")
        poster("Mafia: The Old Country").tap();Thread.sleep(forTimeInterval:1);has("2 games, 8 saves",wait:4);shot("s3-two");has("Upload to PS5",wait:3)
        tap("List",wait:6);shot("s4-list",after:2);has("2 games, 8 saves",wait:4)
        if let one=bring("Mafia") {press(at:CGPoint(x:one.midX,y:one.midY));shot("s5-listone",after:1);has("1 game, 6 saves",wait:4)}
        tap("Select All",wait:5);shot("s6-all",after:1);tap("Select None",wait:5);has("Nothing selected",wait:4)
        tap("Done",wait:6);hasNot("Nothing selected");tap("Covers",wait:6);Thread.sleep(forTimeInterval:1)
        tap("Select",wait:6);kingdom.tap();shot("s7-one",after:1);has("1 game, 6 saves",wait:4)
        tap("Upload to PS5",wait:4);shot("s8-upload",after:3);has("Send to Your PS5",wait:5)
    }
    func kingdomRow() {
        let one=text("Kingdom Come: Deliverance II");guard one.waitForExistence(timeout:8) else{note("MISSING row");return}
        one.tap();note("tapped the row of Kingdom Come")
    }
    /// Smaller and bigger posters, by menu, by keys and with two fingers.
    func testSizes() {
        launch("covers");has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8)
        func wide(_ words:String) {Thread.sleep(forTimeInterval:1.5);note("poster \(Int(kingdom.frame.width)) wide, "+words)}
        wide("at first")
        tap("Sort",wait:8);shot("t0-sortmenu",after:1);tap("Smaller Posters",wait:5);wide("smaller");shot("t1-medium")
        tap("Sort",wait:8);tap("Smaller Posters",wait:5);wide("smallest");shot("t2-small")
        tap("Sort",wait:8);tap("Smaller Posters",wait:5);away();wide("still smallest")
        app.typeKey("+",modifierFlags:.command);wide("one key bigger");app.typeKey("=",modifierFlags:.command);app.typeKey("=",modifierFlags:.command);wide("two keys bigger");shot("t3-huge")
        app.typeKey("-",modifierFlags:.command);wide("one key smaller")
        app.scrollViews.firstMatch.pinch(withScale:0.45,velocity:-1.5);wide("after pinching together")
        app.scrollViews.firstMatch.pinch(withScale:2.2,velocity:1.5);wide("after pulling apart");shot("t4-pinched")
        tap("Select",wait:8);kingdom.tap();shot("t5-ticked",after:1)
        launch("covers",["-keep"]);has("Kingdom Come",wait:60);Thread.sleep(forTimeInterval:6);wide("after a new start")
        app.typeKey("0",modifierFlags:.command)
    }
    /// Only the way back to the same place.
    func testPlace() {
        for name in ["Suckerpunch","ASTRO"] {
            launch("covers",["-gamesAsList","YES"]);has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8)
            app.swipeUp(velocity:.slow);Thread.sleep(forTimeInterval:2)
            let one=app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",name)).firstMatch
            guard one.waitForExistence(timeout:8) else{note("NO "+name);continue}
            let y=one.frame.midY;one.tap();Thread.sleep(forTimeInterval:3);tap("Games",wait:8);shot("place-"+name.prefix(3),after:3);note(name+" back at \(Int(one.frame.midY)), was \(Int(y))")
        }
    }
    func testKeys() {
        launch("covers");has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8)
        for _ in 1...3 {tap("Sort",wait:8);tap("Smaller Posters",wait:5);Thread.sleep(forTimeInterval:1)};away();note("at first \(Int(kingdom.frame.width)) wide")
        for key in ["=","=","-","+","+","-"] {
            app.typeKey(key,modifierFlags:.command);Thread.sleep(forTimeInterval:4);note("after \(key) the poster is \(Int(kingdom.frame.width)) wide")
        }
    }
    /// Pulls the page down by so much of the screen, holds, and lets go. Pictures are taken in between.
    func pull(_ share:Double,_ name:String,_ y:Double=0.35) {
        let from=app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:y)),to=app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:y+share))
        DispatchQueue.global().asyncAfter(deadline:.now()+2.6) {try? XCUIScreen.main.screenshot().pngRepresentation.write(to:Self.folder.appendingPathComponent(name+".png"))}
        from.press(forDuration:0.05,thenDragTo:to,withVelocity:XCUIGestureVelocity(rawValue:500),thenHoldForDuration:2.5)
        note("pulled by \(share)");shot(name+"-after",after:0.3)
    }
    func testPull() {
        launch("covers");has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8)
        pull(0.08,"u1-little");pull(0.28,"u2-saves");Thread.sleep(forTimeInterval:4);pull(0.6,"u3-covers");shot("u3-done",after:1);Thread.sleep(forTimeInterval:4);pull(0.6,"u4-again");Thread.sleep(forTimeInterval:4)
        tap("List",wait:6);Thread.sleep(forTimeInterval:2);pull(0.28,"u5-list");Thread.sleep(forTimeInterval:4);pull(0.6,"u6-listcovers");shot("u6-done",after:1)
        shot("u7-rest",after:4)
    }
    /// The list and the posters come back to the place where they were.
    func testList() {
        launch("covers",["-gamesAsList","YES"]);has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8);shot("v0-list");hasNot("Trosky region")
        app.swipeUp(velocity:.slow);Thread.sleep(forTimeInterval:2);shot("v2-down")
        let career=app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS 'PS5 Backup'")).firstMatch
        if career.waitForExistence(timeout:8) {let y=career.frame.midY;career.tap();note("ok tapped the backup at \(Int(y))");shot("v3-game",after:3);has("Manage",wait:5)
            tap("Games",wait:8);shot("v4-back",after:3);note("back at \(Int(career.frame.midY)), was \(Int(y))")} else {note("NO BACKUP TAG")}
        tap("Covers",wait:6);Thread.sleep(forTimeInterval:2);app.swipeUp(velocity:.slow);Thread.sleep(forTimeInterval:2)
        let last=app.buttons.matching(NSPredicate(format:"label CONTAINS 'version'")).allElementsBoundByIndex.filter{$0.isHittable}.last
        if let last {let y=last.frame.midY,name=last.label;last.tap();Thread.sleep(forTimeInterval:3);tap("Games",wait:8);shot("w0-back",after:3)
            note("poster back at \(Int(app.buttons.matching(NSPredicate(format:"label == %@",name)).firstMatch.frame.midY)), was \(Int(y))")}
    }
    /// Two games in one transfer, one of them edited.
    func testTwoGames() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:90);_=starts("Import from PS5",wait:30);tap("Connect",wait:20);has("Pick Your Games",wait:60);Thread.sleep(forTimeInterval:2)
        for id in ["PPSA12345","PPSA99999"] {
            let all=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",id)).allElementsBoundByIndex.filter{$0.frame.real}
            all.last?.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();note("\(all.count) times "+id);Thread.sleep(forTimeInterval:1)
        }
        shot("x0-picked");app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}.last?.tap()
        has("That is everything",wait:60);leavePS5();has("Saves Imported",wait:60);for _ in 1...2 {tap("All",wait:10);Thread.sleep(forTimeInterval:1)};shot("x1-arrived",after:1)
        _=starts("Decrypt",wait:20);allow();has("Decrypt finished",wait:90);shot("x2-decrypted",after:2)
        put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        tap("Select",wait:8);tap("Select All",wait:8);shot("x3-ticked",after:1);has("2 games, 5 saves",wait:5)
        tapWide("Upload to PS5");shot("x4-window",after:4);has("Both go in one transfer",wait:6);has("Your edits are encrypted first",wait:3)
        tap("Upload 2 Games to PS5",wait:8);shot("x5-going",after:3);shot("x6-going",after:4);has("Your Saves Are on Your PS5",wait:120);shot("x7-sent",after:1)
        heard("said goodbye: 0");heard("got sdimg_playline0 12000000 bytes, changed",wait:3);heard("got sdimg_playline1 3000000 bytes, untouched",wait:3)
        heard("got sdimg_other 2500000 bytes, untouched",wait:3);heard("got sdimg_sce_bu_other 2500000 bytes, untouched",wait:3)
        tap("Done",wait:8);shot("x8-after",after:3)
        // Leaving one out leads to the window of the other one.
        tap("Select",wait:8);tap("Select All",wait:8);tapWide("Upload to PS5");Thread.sleep(forTimeInterval:3);tap("Leave Out",wait:6);shot("x9-one",after:2);has("Uploaded Together",wait:5);tap("Close",wait:6)
    }
    // MARK: New in 0.9.4

    func any(_ words:String)->XCUIElement {app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",words)).firstMatch}
    /// Swipes a row to the left or to the right, not all the way.
    func swipe(_ words:String,left:Bool,_ name:String,_ want:[String],not:[String]=[],files:Bool=false) {
        guard let row=bring(words,files:files) else{note("NO ROW "+words);return}
        let y=row.midY/app.frame.height,side=files ? (0.86,0.5) : (0.29,0.08)
        let from=app.coordinate(withNormalizedOffset:CGVector(dx:left ? side.0 : side.1,dy:y)),to=app.coordinate(withNormalizedOffset:CGVector(dx:left ? side.1 : side.0,dy:y))
        from.press(forDuration:0.05,thenDragTo:to);Thread.sleep(forTimeInterval:1.2);shot(name,after:0.3)
        for one in want {note(app.buttons[one].firstMatch.waitForExistence(timeout:3) ? "ok "+one+" on "+words : "NOT THERE "+one+" on "+words)}
        for one in not {note(app.buttons[one].firstMatch.exists ? "SHOULD NOT BE THERE "+one : "ok no "+one)}
        // Swiped back.
        to.press(forDuration:0.05,thenDragTo:from);Thread.sleep(forTimeInterval:1)
    }
    /// The saves on the left, their files on the right, and what each side offers.
    func testPanels() {
        launch("game");has("Kuttenberg, main quest",wait:120);Thread.sleep(forTimeInterval:6);shot("a1-game")
        for there in ["Last Saved","Size","Export","files. Tap one to edit it"] {has(there,wait:3)};hasNot("Backup / Restore")
        dots("Playline 3");shot("a2-locked",after:1);has("This save is encrypted",wait:4)
        dots("Playline 4");shot("a3-missing",after:12);has("The files of this save are missing",wait:10)
        dots("Trosky region, day 12");shot("a4-files",after:1);has("autosave372.whs",wait:5);hasNot("Show All")
        more();shot("a5-savemenu",after:0.5);for one in ["Show in Files","Re-sign","Details","Delete"] {has(one,wait:2)};hasNot("Rename");hasNot("Backup / Restore");away()
        tap("Export",wait:4);shot("a6-export",after:1);for one in ["Original from PS5","Decrypted Files","Encrypted Save"] {has(one,wait:2)};away()
        if let one=bring("autosave371.whs",files:true) {press(at:CGPoint(x:one.midX,y:one.midY),1.2);shot("a7-filemenu",after:1);for name in ["Show in Files","Replace"] {has(name,wait:2)};hasNot("Undo Changes");away()}
        if let one=bring("Trosky region, day 12") {press(at:CGPoint(x:one.midX,y:one.midY),1.2);shot("a8-hold",after:1);for name in ["Show in Files","Re-sign"] {has(name,wait:2)};hasNot("Backup / Restore");away()}
        swipe("autosave371.whs",left:true,"a9-fileleft",["Delete","Replace"],not:["Undo Changes"],files:true)
        swipe("autosave370.whs",left:false,"b0-fileright",["Show in Files","Export"],files:true)
        swipe("Trosky region, day 12",left:true,"b1-saveleft",["Delete"],not:["Backup / Restore"])
        swipe("Kuttenberg, main quest",left:false,"b2-saveright",["Show in Files","Export"])
    }
    static let editors=["-editorSource","http://127.0.0.1:8099/editors"]
    /// Several things that should be on screen at once.
    func all(_ words:[String],wait:Double=3) {for one in words {has(one,wait:wait)}}
    /// The page of a game: one tree, three dots, swiping, selecting and searching.
    func testTree() {
        launch("game",Self.editors);has("Kuttenberg, main quest",wait:120);has("Wedding Crashers, 17 h 34 min",wait:60);Thread.sleep(forTimeInterval:4);shot("a1-tree")
        all(["This save is encrypted","2 files changed","not on your PS5 yet","Every time you get"])
        _=starts("Get Saves",wait:6);shot("a2-get",after:1);all(["Pick games and copy","Saves other players shared"]);away()
        _=starts("Manage",wait:6);shot("a3-manage",after:1);all(["To upload, export or delete several","Such as American to European","Nothing on your PS5 is touched"]);away()
        _=starts("More for Trosky region, day 12",wait:6);shot("a4-savemenu",after:1);all(["Open in Editor","Show all files in this save","Encrypt and Upload","Name, account and more"])
        _=starts("Files, Show",wait:5);shot("a5-files",after:3);all(["autosave372.whs","All Saves","Add File"]);tap("More",wait:4);shot("a6-filesmenu",after:1);has("To export or delete several");away();tap("All Saves",wait:5)
        _=starts("More for Kuttenberg",wait:6);shot("a7-noeditor",after:1);has("Open in Hex Editor");away()
        _=starts("More for Playline 3",wait:6);shot("a8-locked",after:1);has("To open and edit it");away()
        _=starts("Playline 3",wait:5);shot("a9-question",after:1);has("Decrypt and Open");tap("Cancel",wait:4)
        _=starts("More for Today",wait:6);shot("b0-day",after:1);all(["Export All","of this date go together"]);away()
        swipe("Trosky region, day 12",left:true,"b1-left",["Delete"]);swipe("Kuttenberg, main quest",left:false,"b2-right",["Files","Export"])
        tap("Export",wait:3)
        _=starts("Manage",wait:6);_=starts("Select Saves",wait:5);shot("b3-select",after:1.5);has("Tap what you want")
        if let one=bring("Kuttenberg, main quest") {press(at:CGPoint(x:one.midX,y:one.midY));shot("b4-ticked",after:1);has("1 save",wait:4)}
        tap("Done",wait:5)
    }
    func testSearch() {
        launch("game",Self.editors);has("Wedding Crashers, 17 h 34 min",wait:150);app.textFields["Search all saves of this game"].firstMatch.tap();keyboard();app.typeText("jaunt");shot("b5-found",after:5);has("The Jaunt",wait:20)
        app.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:5)+"autosave37");shot("b6-names",after:2);has("autosave371.whs",wait:5)
    }
    // MARK: Editor

    /// The box of a number, open or not.
    func box(_ name:String)->XCUIElementSnapshot? {let screen=app.frame;return flat().first{$0.label==name && $0.elementType != .staticText && $0.frame.height<60 && $0.frame.width>30 && screen.contains($0.frame)}}
    func words(_ name:String)->String {box(name)?.value as? String ?? "?"}
    func typed(_ name:String)->String {flat().first{$0.elementType == .textField && $0.label==name}?.value as? String ?? "?"}
    func expect(_ what:String,_ is:String,_ now:String) {note((now == `is` ? "ok " : "WRONG ")+what+" is "+now+(now == `is` ? "" : ", not "+`is`))}
    /// The number is in the middle, between the minus and the plus.
    @discardableResult func open(box name:String)->CGRect? {
        guard let before=box(name) else{note("NO BOX \(name), only "+flat().filter{$0.label==name}.map{"\($0.elementType.rawValue) \($0.frame)"}.joined(separator:"; "));return nil}
        press(at:CGPoint(x:before.frame.midX,y:before.frame.midY));Thread.sleep(forTimeInterval:2.5);keyboard2()
        if let after=box(name) {note("box \(name) was at \(Int(before.frame.midX)),\(Int(before.frame.midY)) wide \(Int(before.frame.width)), is at \(Int(after.frame.midX)),\(Int(after.frame.midY)) wide \(Int(after.frame.width))")
            let keys=app.keyboards.firstMatch;if keys.exists {note((after.frame.maxY<=keys.frame.minY-12 ? "ok above" : "WRONG behind")+" the keyboard at \(Int(keys.frame.minY))")} else {note("no keyboard on screen")}}
        return before.frame
    }
    func keyboard2() {let go=app.buttons["Continue"].firstMatch;if go.exists,app.keyboards.count>0 {go.tap();note("keyboard explained itself");Thread.sleep(forTimeInterval:1)}}
    func side(_ up:Bool,_ seconds:Double=0,times:Int=1) {
        let one=app.buttons[up ? "Increase" : "Decrease"].firstMatch
        guard one.exists else{note("NO "+(up ? "PLUS" : "MINUS"));return}
        let place=one.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        for _ in 0..<times {if seconds>0 {place.press(forDuration:seconds)} else {place.tap()}}
        note("\(up ? "plus" : "minus") \(seconds>0 ? "held \(seconds) s" : "\(times) times")")
    }
    func undo() {tap("Undo",wait:3);Thread.sleep(forTimeInterval:1)}
    func editor(_ more:[String]=[]) {launch("game",Self.editors+more);has("Wedding Crashers, 17 h 34 min",wait:150);Thread.sleep(forTimeInterval:3);_=starts("Trosky region, day 12",wait:6);has("Editor 1.3, beta",wait:40)}

    /// Numbers with a minus and a plus, Max All, and one step back and forward.
    func testNumbers() {
        editor();_=starts("Hero",wait:4);shot("n1-hero",after:1.5);all(["Money","Attributes","Works in every chapter","Above 3, the game may be unstable","Can end the current quest","Needs a newer version"])
        let first=words("Gold");note("gold at first "+first)
        open(box:"Gold");shot("n2-open",after:0.5);app.typeText("4321");shot("n3-typed",after:0.5);expect("typed gold","4321",typed("Gold"))
        side(true,times:3);expect("gold after plus","4324",typed("Gold"));Thread.sleep(forTimeInterval:1.5)
        side(true,3);expect("gold held up","999999",typed("Gold"));shot("n4-most");side(false,3);expect("gold held down","0",typed("Gold"));shot("n5-least")
        side(true,1);let part=typed("Gold");note("gold after a second "+part);side(false,3);away2()
        open(box:"Strength");expect("gold is left","0",words("Gold"));shot("n6-other",after:0.5)
        app.typeText("250");away2();has("Outside the limits",wait:5);expect("strength","250",words("Strength"));shot("n7-alarm",after:0.5)
        undo();shot("n8-undo");note("strength after undo "+words("Strength"));has("Outside",wait:1)
        for n in 1...5 {undo();note("undo \(n): gold "+words("Gold"))}
        tap("Redo",wait:3);Thread.sleep(forTimeInterval:1);note("redo: gold "+words("Gold"))
        tap("Max All, Attributes",wait:4);Thread.sleep(forTimeInterval:1.5);shot("n9-max");expect("strength","30",words("Strength"));expect("agility","30",words("Agility"));expect("speed","3",words("Speed"))
        undo();note("after undo of max: "+words("Strength")+", "+words("Agility")+", "+words("Speed"))
        tap("About Attributes",wait:4);shot("p1-help",after:1);has("during the prologue",wait:3);tap("About Hero",wait:4);tap("About Speed",wait:4);shot("p2-helps",after:1)
        app.swipeUp();Thread.sleep(forTimeInterval:1);shot("p3-lower");open(box:"Play Time, minutes");shot("p4-time",after:0.5);side(true);tap("Undo",wait:3);Thread.sleep(forTimeInterval:1);away2();shot("p5-after")
    }
    /// A tap where nothing is.
    /// Two buttons side by side are equally wide.
    func evenButtons(_ one:String,_ other:String) {
        let all=flat().filter{$0.elementType == .button && $0.frame.real},a=all.last{$0.label==one}?.frame,b=all.last{$0.label==other}?.frame
        guard let a,let b else{note("NO PAIR "+one+", "+other);return}
        note((abs(a.width-b.width)<1.5 ? "ok " : "WRONG ")+"\(one) is \(Int(a.width)) wide and \(other) \(Int(b.width))")
    }
    /// Says when something happens, for the video.
    func mark(_ words:String) {note(String(format:"MARK %.2f ",Date().timeIntervalSince1970)+words)}
    /// One tap for everything that is not in the list yet.
    func testAddAll() {
        editor();_=starts("Recipes",wait:4);Thread.sleep(forTimeInterval:1.5);shot("y1-list");tap("Add",wait:4);shot("y2-add",after:2);hasNot("Iron Axe 2");has("Add All 33",wait:4)
        tap("Add All 33",wait:4);Thread.sleep(forTimeInterval:2);shot("y3-added");tap("Add",wait:4);shot("y4-again",after:2);if flat().contains(where:{$0.label.hasPrefix("Add All")}) {note("still offers "+(flat().last{$0.label.hasPrefix("Add All")}?.label ?? ""))}
        press(at:CGPoint(x:app.frame.width*0.4,y:app.frame.height*0.97));Thread.sleep(forTimeInterval:1.5);undo();shot("y5-undone");has("Golden Helmet 4");hasNot("Oak Sword 1");_=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1)
        let name=app.textFields["Name"].firstMatch;if name.exists {note("name is \(Int(name.frame.width)) wide");name.tap();Thread.sleep(forTimeInterval:1);keyboard2();shot("y6-name");app.typeText("A Rather Long Name");Thread.sleep(forTimeInterval:1);note("name is \(Int(name.frame.width)) wide");shot("y7-long");away2()}
        app.swipeUp();Thread.sleep(forTimeInterval:1)
        open(box:"Play Time, hours");shot("y8-hours");open(box:"Play Time, minutes");shot("y9-minutes");away2()
    }
    /// Everything that moves, for a video.
    func testMotion() {
        editor();mark("group");_=starts("Hero",wait:4);Thread.sleep(forTimeInterval:2);mark("number");open(box:"Gold");app.typeText("777");Thread.sleep(forTimeInterval:1);mark("number closes");away2()
        mark("group");_=starts("Items",wait:4);Thread.sleep(forTimeInterval:2);mark("item in");tap("More, Oak Sword 1",wait:4);Thread.sleep(forTimeInterval:2);mark("item back");_=starts("Items",wait:4);Thread.sleep(forTimeInterval:2)
        mark("question");tap("Trosky region, day 12",wait:4);Thread.sleep(forTimeInterval:2);mark("question goes");answer("Don't Save");Thread.sleep(forTimeInterval:2)
        launch("covers",["-chain"]);tap("Get Saves",wait:90);_=starts("Import from PS5",wait:30);Thread.sleep(forTimeInterval:2);mark("connect");tap("Connect",wait:20);allow();has("Pick Your Games",wait:60);Thread.sleep(forTimeInterval:3)
    }
    /// A game opens out of its cover and closes back into it.
    func testOpen() {
        launch("covers");has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8);corner("before")
        mark("there");kingdom.tap();Thread.sleep(forTimeInterval:2.5);has("Trosky region, day 12",wait:5);shot("o1-game",after:0.3);mark("back");tap("Games",wait:6);Thread.sleep(forTimeInterval:2);corner("after");shot("o2-covers",after:0.3)
        // Twice, quickly.
        kingdom.tap();tap("Games",wait:3);Thread.sleep(forTimeInterval:2);corner("after a quick one");shot("o3-quick",after:0.3)
        launch("covers",["-gamesAsList","YES"]);has("Kingdom Come",wait:60);Thread.sleep(forTimeInterval:5);shot("o4-list",after:0.3)
        mark("list there");kingdomRow();Thread.sleep(forTimeInterval:2.5);mark("list back");tap("Games",wait:6);Thread.sleep(forTimeInterval:2);shot("o5-list",after:0.3);has("Last Saved",wait:4)
        mark("last cover");app.swipeUp();Thread.sleep(forTimeInterval:1.5);shot("o6-low",after:0.3)
    }
    /// Every window has the same size. The app writes down how large each one is.
    func testSameSize() {
        pictures(["connecting","pick","copying","arrived","sendnow","getting","work","stepsmany","sent","community","region","restore","encrypt","facts","paused"],[],"sz",wait:7)
    }
    /// The search in the box with the files of a save stays open when the keyboard comes.
    func testBox() {
        editor();_=starts("Wedding Crashers",wait:6);Thread.sleep(forTimeInterval:2);shot("bx1-open")
        let field=app.textFields.allElementsBoundByIndex.last{$0.isHittable};if let field {field.tap();note("tapped "+field.label)} else {note("NO SEARCH in the box")}
        Thread.sleep(forTimeInterval:2);keyboard2();shot("bx2-keyboard",after:0.5);has("Newest",wait:3);app.typeText("jaunt");Thread.sleep(forTimeInterval:2);shot("bx3-found",after:0.5);has("The Jaunt",wait:5)
        let typed=app.textFields.allElementsBoundByIndex.last{$0.isHittable};note("search "+(typed.map{"is there, says \($0.value as? String ?? "")"} ?? "IS NOT TO BE SEEN"));let keys=app.keyboards.firstMatch.frame.minY
        if let one=flat().first(where:{$0.elementType == .button && $0.label.contains("The Jaunt") && $0.frame.real && $0.frame.minY>230 && $0.frame.maxY<keys-15}) {press(at:CGPoint(x:one.frame.midX,y:one.frame.midY));Thread.sleep(forTimeInterval:3);shot("bx4-chosen",after:0.5)} else {note("NO FILE found")}
        // A choice low on the page, with the keyboard.
        _=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1);app.swipeUp();Thread.sleep(forTimeInterval:1);choice("Weapon","Bow","Silver Bow 3","bx5")
        list2("Gear","Worn");choice("Item","Bow","Silver Bow 3","bx6")
    }
    func list2(_ group:String,_ name:String) {
        _=starts(group,wait:4);Thread.sleep(forTimeInterval:1);list(name);let piece=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'More, '")).firstMatch;if piece.waitForExistence(timeout:4) {piece.tap()} else {note("NO PIECE")};Thread.sleep(forTimeInterval:1.5)
    }
    /// The search in the box of a choice.
    func choice(_ name:String,_ typed:String,_ found:String,_ picture:String) {
        tap(name,wait:4);Thread.sleep(forTimeInterval:1.5);shot(picture+"-box",after:0.3)
        let search=app.textFields["Search"].firstMatch;guard search.waitForExistence(timeout:4) else{note("NO SEARCH in "+name);return}
        search.tap();Thread.sleep(forTimeInterval:2);keyboard2();shot(picture+"-keyboard",after:0.3)
        guard app.textFields["Search"].firstMatch.exists,app.keyboards.count>0 else{note("CLOSED when the keyboard came: "+name);return}
        app.typeText(typed);Thread.sleep(forTimeInterval:1.5);shot(picture+"-found",after:0.3);_=starts(found,wait:4);Thread.sleep(forTimeInterval:1.5);shot(picture+"-chosen",after:0.3);has(found,wait:3)
    }
    /// A save that is ready to upload stays ready when only the dates of its files change. A real change counts.
    func testTouched() {
        launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("tc0-decrypting");put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:4);has("1 file changed",wait:8);menu(0);tap("Export",wait:5);answer("Encrypted Save",wait:4)
        let share=app.otherElements["ActivityListView"].firstMatch;note(share.waitForExistence(timeout:90) ? "ok the share sheet came" : "NO SHARE SHEET");app.coordinate(withNormalizedOffset:CGVector(dx:0.03,dy:0.5)).tap();Thread.sleep(forTimeInterval:3)
        has("ready to upload",wait:8);dates("ready");shot("tc1-ready")
        if let root=documents()?.appendingPathComponent("Decrypted"),let name=files("Decrypted").first(where:{$0.contains("sdimg_playline0") && $0.hasSuffix("slot.bin")}) {
            let path=root.appendingPathComponent(name).path;do {try FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:path);note("ok touched")} catch {note("CANNOT TOUCH \(error)")}
        } else {note("NO FILE to touch")}
        leave();dates("touched");has("ready to upload",wait:5);hasNot("1 file changed");shot("tc2-touched")
        app.terminate();launch("covers",["-chain","-keep"]);_=starts("PPSA12345",wait:60);Thread.sleep(forTimeInterval:4);has("ready to upload",wait:5);hasNot("1 file changed")
        put([0x9F,0x86,0x01,0],[1,2,3,4]);leave();has("1 file changed",wait:8);shot("tc3-changed")
    }
    /// The covers that are on the screen, from the top left.
    func covers()->[(String,CGRect)] {
        flat().filter{$0.elementType == .button && $0.label.contains("version") && $0.frame.real && $0.frame.height>120}.map{($0.label.components(separatedBy:",")[0],$0.frame)}
            .sorted{abs($0.1.minY-$1.1.minY)>20 ? $0.1.minY<$1.1.minY : $0.1.minX<$1.1.minX}
    }
    func corner(_ words:String) {
        let all=covers(),edge:CGFloat=90;guard let one=all.first(where:{$0.1.maxY-edge>$0.1.height*0.35}) else{note("NO COVERS "+words);return}
        note("\(words): at the top left \(one.0), \(Int(one.1.minX)),\(Int(one.1.minY)), \(Int(one.1.width)) wide, \(all.count) on screen")
    }
    func testCorner() {
        launch("covers");has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8);corner("at first")
        let page=app.scrollViews.firstMatch;page.pinch(withScale:2.2,velocity:1.5);Thread.sleep(forTimeInterval:2);corner("larger")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.8)).press(forDuration:0.05,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.32)));Thread.sleep(forTimeInterval:2);corner("scrolled");shot("z1-scrolled")
        mark("pinch together");page.pinch(withScale:0.35,velocity:-0.5);Thread.sleep(forTimeInterval:2);corner("pinched together");shot("z2-together")
        mark("pinch apart");page.pinch(withScale:3,velocity:0.8);Thread.sleep(forTimeInterval:2);corner("pulled apart");shot("z3-apart")
        mark("key");app.typeKey("-",modifierFlags:.command);Thread.sleep(forTimeInterval:1.5);corner("one key smaller");app.typeKey("+",modifierFlags:.command);Thread.sleep(forTimeInterval:1.5);corner("one key larger");shot("z4-keys")
        mark("list");tap("Sort",wait:5);shot("z5-sort",after:1)
    }
    func away2() {press(at:CGPoint(x:app.frame.width*0.31,y:68));Thread.sleep(forTimeInterval:1.5);note(app.keyboards.count==0 ? "ok keyboard closed" : "KEYBOARD STILL THERE")}
    /// What came with 1.6.0 at the end: labels, the buttons of short lists, the number of gems, and headings that open and close.
    /// A list with a page of its own. Its row also has a button for help, so the tap goes to the right of it.
    func list(_ name:String) {
        guard let one=flat().last(where:{$0.label.hasPrefix(name) && $0.frame.real && $0.frame.minX>app.frame.width*0.2})?.frame else{note("NO LIST "+name);return}
        press(at:CGPoint(x:app.frame.width*0.85,y:one.midY));note("opened the list "+name);Thread.sleep(forTimeInterval:2)
    }
    func testNew() {
        editor();for one in ["Undo","Redo","Save"] {hasNot(one)};has("Not Tested",wait:3);shot("v1-quick",after:0.5)
        _=starts("Gear",wait:4);Thread.sleep(forTimeInterval:2);shot("v2-gear");all(["Worn","Take it off in the game","In the Bag","In the Shop","Only after the tournament"]);hasNot("Critical Chance 60, 1 Gem");list("Worn");shot("v2b-worn");has("Max Level",wait:3);has("Critical Chance 60, 1 Gem",wait:3);hasNot("Weight 21")
        open(box:"Level");shot("v3-open",after:0.5);side(false);expect("level","12",typed("Level"));away2();expect("level","12",words("Level"));all(["Undo","Redo","Save 1 Change"]);shot("v4-changed",after:0.5)
        _=starts("Max Level",wait:4);Thread.sleep(forTimeInterval:1.5);expect("max level","13",words("Level"));shot("v5-max")
        undo();undo();has("Redo",wait:2);hasNot("Save 1 Change");shot("v6-undone",after:0.5)
        let piece=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'More, Iron Axe'")).firstMatch;if piece.waitForExistence(timeout:4) {piece.tap()} else {note("NO PIECE")};Thread.sleep(forTimeInterval:1);tap("Item",wait:4);Thread.sleep(forTimeInterval:2);shot("v6b-options");all(["Search","Sort By","Filters","Weapons"])
        app.textFields["Search"].firstMatch.tap();keyboard2();app.typeText("Silver Bow");Thread.sleep(forTimeInterval:1);_=starts("Silver Bow",wait:4);Thread.sleep(forTimeInterval:1.5);shot("v6c-swapped");note(flat().contains{$0.label=="Silver Bow 3" && $0.elementType == .staticText} ? "ok the title follows" : "WRONG title");expect("level of the other piece","1",words("Level"));tap("Item",wait:4);Thread.sleep(forTimeInterval:2);app.textFields["Search"].firstMatch.tap();app.typeText("Iron Axe 2");Thread.sleep(forTimeInterval:1);_=starts("Iron Axe 2",wait:4);Thread.sleep(forTimeInterval:1.5);expect("level after swapping back","13",words("Level"));hasNot("Save 1 Change");shot("v6d-back");_=starts("Gear",wait:4);Thread.sleep(forTimeInterval:1)
        list("In the Bag");shot("v7-bag");all(["Max Level","Sort By"]);let more=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'More, '")).firstMatch;if more.waitForExistence(timeout:4) {more.tap()} else {note("NO MORE")};shot("v8-piece",after:1.5);all(["Gem 1","Critical Chance","Not Tested"]);hasNot("Gems")
        app.swipeUp();Thread.sleep(forTimeInterval:1);shot("v8b-below");tap("Delete",wait:4);shot("v8c-delete",after:1);if app.buttons["Cancel"].firstMatch.exists {tap("Cancel",wait:3)} else {note("NO QUESTION before deleting")}
        _=starts("Collection",wait:4);Thread.sleep(forTimeInterval:2);shot("v9-closed");all(["Tattoos, 50","God Favours, 10"]);hasNot("Look 1")
        tap("Hair and Beards, 12",wait:4);Thread.sleep(forTimeInterval:1.5);has("Look 51",wait:3);shot("w1-open");tap("Hair and Beards, 12",wait:4);Thread.sleep(forTimeInterval:1.5);hasNot("Look 51")
        app.textFields["Search"].firstMatch.tap();keyboard2();app.typeText("Look 88\n");Thread.sleep(forTimeInterval:1.5);has("Look 88",wait:3);shot("w2-found")
        _=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1);shot("w3-hero");open(box:"Speed");app.typeText("5");away2();Thread.sleep(forTimeInterval:1);has("Not Tested",wait:3);shot("w4-untested")
        _=starts("World",wait:4);shot("w5-world",after:1.5);has("Not Tested",wait:3)
    }
    /// Actions, choices, rows and short lists.
    func testEdit() {
        editor();shot("c1-open",after:1);has("The tournament has not started",wait:3);hasNot("Undo");hasNot("Redo");hasNot("Save")
        tap("Apply Ready for Anything",wait:4);Thread.sleep(forTimeInterval:1);tap("Apply Repair Everything",wait:4);has("Repaired",wait:6);shot("c2-quick")
        app.switches["Show the Whole Map"].firstMatch.tap();has("give away their places",wait:5);tap("Continue",wait:4);Thread.sleep(forTimeInterval:1);undo()
        _=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1)
        tap("Difficulty",wait:4);shot("c6-choice",after:1.5);_=starts("Hard",wait:4);Thread.sleep(forTimeInterval:1)
        let name=app.textFields["Name"].firstMatch;if name.exists {name.tap();Thread.sleep(forTimeInterval:1);keyboard2();app.typeText("x");_=starts("Save 3",wait:3);Thread.sleep(forTimeInterval:2);shot("c7-savetyped");note("save says "+flat().filter{$0.elementType == .button && $0.label.hasPrefix("Save")}.map(\.label).joined(separator:"|"))} else {note("NO NAME")}
        _=starts("Items",wait:4);Thread.sleep(forTimeInterval:2);shot("d1-items");all(["Carried","Oak Sword 1","Amount","Max All"])
        if let one=box("Amount") {press(at:CGPoint(x:one.frame.midX,y:one.frame.midY));Thread.sleep(forTimeInterval:1.5);keyboard2();shot("d1b-amount");side(true,2.5);expect("amount","99",typed("Amount"));away2()} else {note("NO AMOUNT")}
        undo();tap("Add",wait:4);shot("d2-add",after:2);_=starts("Golden Helmet 4",wait:5);has("only after his quest",wait:5);tap("Continue",wait:4);Thread.sleep(forTimeInterval:2);shot("d3-added");has("Golden Helmet 4",wait:3);_=starts("Items",wait:4);Thread.sleep(forTimeInterval:1)
        tap("More, Oak Sword 1",wait:4);shot("d4-row",after:1.5);all(["Condition","Repair"]);undo();_=starts("Items",wait:4);Thread.sleep(forTimeInterval:1)
        undo();undo();undo();undo();undo();undo();shot("d4b-undone");tap("Max All",wait:4);Thread.sleep(forTimeInterval:2);shot("d4c-max")
        tap("Trosky region, day 12",wait:4);has("Save Your Changes?",wait:5);answer("Don't Save");Thread.sleep(forTimeInterval:2);has("Wedding Crashers",wait:5)
    }
    /// The rest of the editor: long lists, trees, saving and another file.
    func testEditMore() {
        editor();_=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1)
        open(box:"Gold");shot("d00-open",after:0.3);app.typeText("4321");expect("typed gold","4321",typed("Gold"));shot("d01-typed",after:0.3);away2();shot("d02-away",after:0.3);open(box:"Strength");app.typeText("250");away2();expect("gold","4,321",words("Gold"));open(box:"Agility");app.typeText("9");expect("the same key","9",typed("Agility"));app.typeText("5");expect("two keys","95",typed("Agility"));app.typeText(XCUIKeyboardKey.delete.rawValue);app.typeText(XCUIKeyboardKey.delete.rawValue);expect("empty","",typed("Agility"));app.typeText("12");away2();expect("agility","12",words("Agility"));open(box:"Agility");app.typeText(XCUIKeyboardKey.delete.rawValue);expect("one delete","",typed("Agility"));shot("d0-empty");away2();expect("agility again","12",words("Agility"))
        _=starts("Perks",wait:4);Thread.sleep(forTimeInterval:2);shot("d5-perks");app.switches["Perk 1"].firstMatch.tap();Thread.sleep(forTimeInterval:1.5);shot("d6-perk")
        _=starts("World",wait:4);shot("d7-world",after:2);all(["Places","Quests"]);if let one=flat().last(where:{$0.label=="By region" && $0.frame.real})?.frame {press(at:CGPoint(x:one.midX,y:one.midY))};Thread.sleep(forTimeInterval:2);shot("d8-tree");_=starts("Region A",wait:4);shot("d9-open",after:1.5)
        _=starts("World",wait:4);Thread.sleep(forTimeInterval:1);list("Quests");_=starts("The Jaunt",wait:4);Thread.sleep(forTimeInterval:1);_=starts("Steps",wait:4);shot("e2-steps",after:2);has("Step 5",wait:4)
        _=starts("Save ",wait:4);shot("e3-anyway",after:1.5);has("1 value is outside",wait:4);tap("Save",wait:4);Thread.sleep(forTimeInterval:3);shot("e4-saved");all(["Editor 1.3, beta"])
        _=starts("Wedding Crashers",wait:4);shot("e5-box",after:3);all(["Newest","Older","Other saves from this date","Laboratores"]);_=starts("The Jaunt",wait:4);shot("e6-older",after:1.5);away()
        tap("Advanced",wait:5);shot("e7-advanced",after:3);has("Byte order",wait:8)
        tap("Editor",wait:5);has("Editor 1.3, beta",wait:20);_=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1);shot("e8-kept");expect("gold","4,321",words("Gold"));expect("strength","250",words("Strength"))
        server("editors list",1);server("editor PPSA21704",1)
    }
    /// Unsaved changes are there after iPadOS ended the engine, and after the whole app was closed.
    func testKeep() {
        editor();_=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1);open(box:"Gold");app.typeText("777");away2();tap("Max All, Attributes",wait:4);Thread.sleep(forTimeInterval:1)
        try? Data().write(to:Self.folder.appendingPathComponent("stop-engine"));Thread.sleep(forTimeInterval:3);heard("engine stopped",wait:10)
        open(box:"Agility");side(false);Thread.sleep(forTimeInterval:1);away2();expect("gold after a restart","777",words("Gold"));expect("agility","29",words("Agility"));expect("strength","30",words("Strength"));hasNot("The editor stopped");shot("r1-again")
        try? Data().write(to:Self.folder.appendingPathComponent("stop-engine"));Thread.sleep(forTimeInterval:3);_=starts("Items",wait:4);Thread.sleep(forTimeInterval:3);shot("r2-items");has("Oak Sword 1",wait:5)
        app.terminate();editor(["-keep"]);shot("r3-ask",after:1);has("Restore Unsaved Changes?",wait:5);has("3 changes",wait:1);answer("Restore");Thread.sleep(forTimeInterval:2);_=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1);shot("r4-back")
        expect("gold","777",words("Gold"));expect("agility","29",words("Agility"));_=starts("Save ",wait:4);Thread.sleep(forTimeInterval:3)
        app.terminate();editor(["-keep"]);Thread.sleep(forTimeInterval:2);hasNot("Restore Unsaved");_=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1);expect("gold saved","777",words("Gold"));shot("r5-saved")
    }
    /// Re-sign and Change Region, from the page of a game and from the buttons of the first page.
    func testForGame() {
        launch("game",Self.editors);has("Kuttenberg, main quest",wait:150);Thread.sleep(forTimeInterval:3)
        _=starts("Manage",wait:6);Thread.sleep(forTimeInterval:1);_=starts("Re-sign a Save",wait:5);shot("s1-resign",after:2);note("games in the window: "+flat().filter{$0.elementType == .button && $0.frame.real && ($0.label.contains("Kingdom") || $0.label.contains("Final") || $0.label.contains("Balatro") || $0.label.contains("PPSA"))}.map(\.label).joined(separator:" | "));tap("Close",wait:4);Thread.sleep(forTimeInterval:1.5)
        _=starts("Manage",wait:6);Thread.sleep(forTimeInterval:1);_=starts("Change Region",wait:5);shot("s2-region",after:3);tap("Close",wait:4);Thread.sleep(forTimeInterval:1.5)
        launch("covers");has("Kingdom Come",wait:90);_=starts("Region / Re-sign",wait:6);Thread.sleep(forTimeInterval:1);_=starts("Re-sign a Save",wait:5);shot("s3-all",after:2)
        launch("game",["-narrow"]);has("Kuttenberg, main quest",wait:90);_=starts("Manage",wait:6);Thread.sleep(forTimeInterval:1);_=starts("Re-sign a Save",wait:5);shot("s4-narrow",after:2)
    }
    /// The editor in light, half a screen and upright.
    func testEditorShapes() {
        launch("game",Self.editors+["-light"]);has("Wedding Crashers, 17 h 34 min",wait:150);_=starts("Trosky region, day 12",wait:6);has("Editor 1.3, beta",wait:40);_=starts("Hero",wait:4);tap("About Hero",wait:4);shot("t1-light",after:1)
        XCUIDevice.shared.orientation = .portrait;Thread.sleep(forTimeInterval:3);shot("t2-upright");open(box:"Agility");shot("t3-typing",after:1);away2();_=starts("Items",wait:4);shot("t4-items",after:2);XCUIDevice.shared.orientation = .landscapeLeft
        launch("game",Self.editors+["-narrow"]);has("Wedding Crashers, 17 h 34 min",wait:150);_=starts("Trosky region, day 12",wait:6);has("Editor 1.3, beta",wait:40);tap("Quick Changes",wait:4);shot("t5-menu",after:1);tap("Hero",wait:4);shot("t6-hero",after:2);open(box:"Strength");shot("t7-typing",after:1);away2();tap("Hero",wait:4);Thread.sleep(forTimeInterval:1);tap("Items",wait:4);shot("t8-items",after:2)
    }
    /// Files the editor does not know, another version of the game, and a narrow window.
    func testEditOther() {
        launch("game",Self.editors+["-narrow"]);has("Wedding Crashers, 17 h 34 min",wait:150);shot("g1-narrow",after:2);_=starts("Manage",wait:5);shot("g2-manage",after:1);away()
        _=starts("Trosky region, day 12",wait:6);has("Editor 1.3, beta",wait:40);shot("g3-editor",after:1);tap("Quick Changes",wait:4);tap("Items",wait:4);shot("g4-items",after:2);tap("Advanced",wait:4);shot("g5-advanced",after:2)
        launch("game",Self.editors);has("Wedding Crashers, 17 h 34 min",wait:90);_=starts("Kuttenberg, main quest",wait:6);has("Byte order",wait:30);shot("g6-hex",after:1);has("not made for this file")
        launch("work");has("Stop",wait:60);shot("h9-work",after:3);hasNot("Pause")
    }
    /// An encrypted save is decrypted and opens. If somebody goes away meanwhile, it is only offered.
    func testOpenAfter() {
        launch("covers",["-chain"]+Self.editors);tap("Get Saves",wait:90);_=starts("Import from PS5",wait:30);tap("Connect",wait:20);has("Pick Your Games",wait:60)
        let games=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH 'PPSA12345'"));_=games.firstMatch.waitForExistence(timeout:15)
        games.allElementsBoundByIndex.filter{$0.frame.real}.last?.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();Thread.sleep(forTimeInterval:1)
        app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}.last?.tap();has("PPSA99999",wait:60);Thread.sleep(forTimeInterval:3)
        leavePS5();has("Saves Imported",wait:60);tap("Later",wait:10);Thread.sleep(forTimeInterval:2);_=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:3);shot("k1-game")
        _=starts("Playline 0",wait:8);shot("k2-question",after:1);tap("Decrypt and Open",wait:5);allow();shot("k3-decrypting",after:2);has("Byte order",wait:90);shot("k4-open",after:1)
        app.buttons.matching(NSPredicate(format:"label CONTAINS 'slot.bin'")).firstMatch.tap();shot("k5-box",after:2);has("Other saves from this date");away();away()
        app.typeKey("[",modifierFlags:.command);Thread.sleep(forTimeInterval:3);shot("k6-back")
        _=starts("Playline 1",wait:8);tap("Decrypt and Open",wait:5);Thread.sleep(forTimeInterval:1);tap("Games",wait:4);has("Decrypt finished",wait:90);shot("k7-offered",after:1);hasNot("Byte order");tap("Open",wait:5);has("Byte order",wait:20);shot("k8-open",after:1)
    }
    /// The covers follow two fingers.
    func testPinch() {
        launch("covers");has("Kingdom Come",wait:90);Thread.sleep(forTimeInterval:8);shot("h0-covers")
        func wide(_ words:String) {Thread.sleep(forTimeInterval:1.5);note("cover \(Int(kingdom.frame.width)) wide, "+words)}
        wide("at first");tap("Sort",wait:8);tap("Smaller Covers",wait:5);Thread.sleep(forTimeInterval:3);wide("smaller");shot("h1-smaller")
        app.scrollViews.firstMatch.pinch(withScale:0.45,velocity:-1.5);wide("after pinching together");shot("h2-together")
        app.scrollViews.firstMatch.pinch(withScale:2.2,velocity:1.5);wide("after pulling apart");shot("h3-apart")
        app.scrollViews.firstMatch.pinch(withScale:4,velocity:3);wide("as large as it goes");shot("h4-largest")
        _=starts("Get Saves",wait:5);shot("h5-get",after:1);away();_=starts("Region / Re-sign",wait:5);shot("h6-region",after:1);away()
        launch("arrived");has("Select All Games",wait:60);shot("h7-arrived",after:2);tap("Select All Games",wait:4);shot("h8-all",after:1);has("Select None")
        launch("work");has("Stop",wait:60);shot("h9-work",after:3);hasNot("Pause")
    }
    /// The name of a save is changed in its details.
    func testName() {
        launch("game");has("Trosky region, day 12",wait:120);Thread.sleep(forTimeInterval:6);shot("b3-page")
        dots("Kuttenberg, main quest");more();tap("Details",wait:4);shot("b3-details",after:6);has("Only changes the name",wait:10)
        let field=app.textFields["Name"].firstMatch
        if field.waitForExistence(timeout:10) {field.tap();keyboard();app.typeText(" renamed\n");tap("Close",wait:5);has("renamed",wait:6);shot("b4-renamed")} else {note("NO NAME FIELD")}
        for n in 1...3 {
            guard let one=bring("playline0.whs",files:true) else{break}
            press(at:CGPoint(x:one.midX,y:one.midY));note("pressed \(n) at \(one)");Thread.sleep(forTimeInterval:6);shot("b5-editor\(n)",after:0.5)
            if app.buttons["Undo"].firstMatch.waitForExistence(timeout:6) {note("ok the editor came with press \(n)");break}
        }
    }
    /// Sorting and finding files, and the keyboard.
    func testFind() {
        launch("game");has("Kuttenberg, main quest",wait:120);Thread.sleep(forTimeInterval:6)
        dots("Trosky region, day 12")
        for (n,name) in ["Name","Size","Last Saved"].enumerated() {
            guard let one=flat().filter({$0.label==name && $0.elementType == .button && $0.frame.real}).last else{note("NO TITLE "+name);continue}
            press(at:CGPoint(x:one.frame.midX,y:one.frame.midY));Thread.sleep(forTimeInterval:1.5)
            note("by \(name): "+flat().filter{$0.label.contains(".whs") && $0.elementType == .button}.prefix(3).map(\.label).joined(separator:" | "));shot("c\(n)-by",after:0.3)
        }
        let field=app.textFields["Search all files of this game"].firstMatch
        guard field.waitForExistence(timeout:8) else{note("NO SEARCH FIELD");return}
        field.tap();Thread.sleep(forTimeInterval:2);keyboard();app.typeText("autosave35");shot("c4-search",after:3);has("files found",wait:8)
        app.typeText("xyz");Thread.sleep(forTimeInterval:3);has("No file has that name",wait:15);shot("c5-nothing",after:1)
        tap("Clear search",wait:4);Thread.sleep(forTimeInterval:1);field.tap();app.typeText("playline0");shot("c6-several",after:3);has("1 file found",wait:6)
        if let one=bring("playline0.whs",files:true,pulls:2) {press(at:CGPoint(x:one.midX,y:one.midY));shot("c7-editor",after:5);has("matches",wait:8)
            app.coordinate(withNormalizedOffset:CGVector(dx:0.05,dy:0.045)).tap();Thread.sleep(forTimeInterval:3);shot("c8-back",after:1);has("1 file found",wait:4);note(app.keyboards.count==0 ? "ok no keyboard after the editor" : "KEYBOARD CAME BACK")}
    }
    /// The list with games only, selecting, and the menu of a game.
    func testPicking() {
        launch("list",["-gamesAsList","YES"]);has("Kingdom Come",wait:120);Thread.sleep(forTimeInterval:6);shot("d1-list");hasNot("Trosky region");hasNot("Pick Up Where")
        tap("Select",wait:5);shot("d2-select",after:1)
        if let one=bring("Kingdom Come") {press(at:CGPoint(x:one.midX,y:one.midY))};shot("d3-ticked",after:1);has("1 game, ",wait:4)
        tap("Select All",wait:4);shot("d4-all",after:1);has("Decrypt ",wait:3);tap("Done",wait:4);Thread.sleep(forTimeInterval:1)
        if let one=bring("Kingdom Come") {press(at:CGPoint(x:one.midX,y:one.midY),1.2);shot("d5-gamemenu",after:1);for name in ["Decrypt All","Show in Files","Export All","Delete Game"] {has(name,wait:2)};for name in ["Encrypt All","Get Latest","Refresh Cover"] {hasNot(name)};away()}
        if let one=bring("Kingdom Come") {press(at:CGPoint(x:one.midX,y:one.midY));Thread.sleep(forTimeInterval:3);shot("d6-game")}
        tap("Select",wait:5);shot("d7-picking",after:1)
        if let day=bring("Today at") {press(at:CGPoint(x:day.midX,y:day.midY));shot("d8-day",after:1);has(" saves",wait:2)}
        tap("Select All",wait:4);shot("d9-everything",after:1);has("Decrypt ",wait:3);tap("Done",wait:4)
        _=starts("Manage",wait:6);shot("e0-manage",after:1);for name in ["Delete Earlier Copies","Backup / Restore"] {has(name,wait:3)};away()
        tap("Get Saves",wait:4);shot("e1-get",after:1);hasNot("Add an Encrypted Save");away()
        launch("pick");has("Pick Your Games",wait:90);Thread.sleep(forTimeInterval:3);shot("e2-pick");tap("Select All",wait:4);shot("e3-all",after:1);has("games, ",wait:3);tap("Select None",wait:4);has("Tick the games",wait:3)
        tap("Covers",wait:4);shot("e4-covers",after:2);has("All Games",wait:3)
        launch("accounts");has("PSN Accounts",wait:90);shot("e5-accounts",after:3);has("On Your PS5",wait:3)
        if let one=bring("Default",files:true,pulls:1) ?? bring("Default",pulls:1) {press(at:CGPoint(x:one.midX,y:one.midY));shot("e6-account",after:2);has("Delete",wait:4)}
    }
    /// The same pages in light, half a screen and upright.
    func testShapes() {
        pictures(["game"],["-light"],"f1",wait:14);pictures(["game","covers"],["-narrow"],"f2",wait:14);pictures(["list"],["-narrow","-gamesAsList","YES"],"f3",wait:14)
        launch("game",["-narrow"]);has("Kuttenberg, main quest",wait:60);Thread.sleep(forTimeInterval:3);_=starts("Decrypted, Trosky region, day 12",wait:4);shot("f4-files",after:2);has("Search the files",wait:1);tap("Saves",wait:4);shot("f5-saves",after:1)
        launch("game");XCUIDevice.shared.orientation = .portrait;shot("f6-upright",after:16);XCUIDevice.shared.orientation = .landscapeLeft
    }
    /// An encrypted file from the Files app: the app asks what to do with it.
    func testImport() {
        launch("import",["-chain"]);has("This Save Is Encrypted",wait:120);shot("i6-ask",after:1);answer("Keep Encrypted",wait:5);shot("i7-keep",after:3);has("Owner unknown",wait:5)
        launch("import",["-chain"]);has("This Save Is Encrypted",wait:120);tap("Cancel",wait:5);Thread.sleep(forTimeInterval:2);hasNot("This Save Is Encrypted");shot("i8-cancelled")
        launch("import",["-chain"]);has("This Save Is Encrypted",wait:120);answer("Decrypt",wait:5);allow();has("Decrypt finished",wait:90);hasNot("Resume");shot("i9-decrypted",after:2);note("files "+files("Decrypted").joined(separator:", "))
    }
    /// The encrypted file of an edited save is made first and then exported.
    func testExportEncrypted() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:120);getAll("g0-decrypting")
        put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:4);shot("g1-game");menu(0)
        tap("Export",wait:5);answer("Encrypted Save",wait:4);shot("g2-encrypting",after:1);has("Encrypting",wait:4)
        let share=app.otherElements["ActivityListView"].firstMatch;note(share.waitForExistence(timeout:90) || app.navigationBars["UIActivityContentView"].exists ? "ok the share sheet came" : "NO SHARE SHEET");shot("g3-share",after:2)
        note("files "+files("Encrypted").joined(separator:", "))
    }
    /// Decrypting starts while the PS5 still waits for an answer, and the PS5 can be let go from everywhere.
    func testStillConnected() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:90);_=starts("Import from PS5",wait:30);tap("Connect",wait:20);has("Pick Your Games",wait:60);has("Disconnecting restarts your PS5",wait:5)
        note(app.textFields["Search"].firstMatch.exists ? "ok a search for two games" : "NO SEARCH")
        let games=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH 'PPSA12345'"));_=games.firstMatch.waitForExistence(timeout:15)
        games.allElementsBoundByIndex.filter{$0.frame.real}.last?.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();Thread.sleep(forTimeInterval:1)
        app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}.last?.tap()
        has("PPSA99999",wait:60);Thread.sleep(forTimeInterval:2);tap("Close",wait:8);Thread.sleep(forTimeInterval:2);shot("k0-bar");has("Your PS5 is still connected",wait:4);has("To play, tap Show and disconnect it",wait:2);has("More Games",wait:2);has("PS5 connected",wait:2);hasNot("Disconnect from PS5")
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:2);_=starts("More for Playline 0",wait:8);tap("Decrypt",wait:5);allow();shot("k1-decrypting",after:0.5);hasNot("Starts when your PS5 is done");has("Your PS5 is still connected",wait:3)
        has("Decrypt finished",wait:60);shot("k2-decrypted",after:1);has("Your PS5 is still connected",wait:3)
        tap("More Games",wait:5);has("Pick Your Games",wait:8);shot("k3-more",after:1);tap("Close",wait:5);Thread.sleep(forTimeInterval:1)
        _=starts("More for Playline 1",wait:8);tap("Decrypt",wait:5);Thread.sleep(forTimeInterval:0.3);has("Stop Decrypting",wait:3);_=starts("Your PS5 is still connected",wait:4);shot("k4-window",after:0.7)
        has("Decrypt finished",wait:60);if app.buttons["Done"].firstMatch.exists {tap("Done",wait:2)};if app.buttons["Close"].firstMatch.exists {tap("Close",wait:2)}
        tap("Show",wait:5);has("Still connected. Disconnect it to play",wait:6);shot("k5-status",after:1);tapWide("Disconnect",last:true);shot("k5-ask",after:1);has("Your PS5 restarts by itself",wait:5);answer("Disconnect",wait:5);shot("k6-restarting",after:0.7);Thread.sleep(forTimeInterval:8);shot("k7-after");hasNot("Your PS5 is still connected")
        heard("a transfer from the PS5 is over, finished: true",wait:20)
    }
    /// Right after an import: the PS5 is still connected, and the PS5 status disconnects it.
    func testDisconnect() {
        launch("covers",["-chain"])
        tap("Get Saves",wait:90);_=starts("Import from PS5",wait:30);tap("Connect",wait:20);has("Pick Your Games",wait:60)
        let games=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH 'PPSA12345'"));_=games.firstMatch.waitForExistence(timeout:15)
        games.allElementsBoundByIndex.filter{$0.frame.real}.last?.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();Thread.sleep(forTimeInterval:1)
        app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}.last?.tap()
        has("PPSA99999",wait:60);Thread.sleep(forTimeInterval:2);has("Imported just now",wait:10);shot("k4-imported");evenButtons("Disconnect","Import")
        _=starts("Last Copied",wait:5);shot("k4b-bycopied",after:1);tap("Covers",wait:5);shot("k4c-covers",after:2);has("Imported just now",wait:3);tap("List",wait:5)
        tap("Close",wait:8);has("Your PS5 is still connected",wait:10)
        tap("Show",wait:5);has("Still connected. Disconnect it to play",wait:10);shot("k5-status",after:1);tapWide("Disconnect",last:true);has("Disconnect from PS5?",wait:8);has("Your PS5 restarts",wait:5);shot("k5-ask");answer("Disconnect",wait:5);shot("k6-restarting",after:0.7);Thread.sleep(forTimeInterval:8);shot("k7-after");hasNot("Your PS5 is still connected")
        heard("a transfer from the PS5 is over, finished: true",wait:20)
    }
    /// The window of the work, with its steps, while the PS5 is connected and after something went wrong.
    func testDetails() {
        launch("connectedwork");has("Decrypting Your Save",wait:90);shot("j0-window",after:2);has("Decrypting carries on without it",wait:4)
        tap("Details",wait:6);shot("j1-details",after:2);for one in ["Uploaded to GarlicSaves","From place 3 of 9","Decrypted on GarlicSaves","Downloading from GarlicSaves","Copy Log","Share Log"] {has(one,wait:3)}
        tap("Copy Log",wait:4);has("Copied",wait:2)
        tap("Hide",wait:6);Thread.sleep(forTimeInterval:1);shot("j2-bar",after:1);has("Decrypting 1 save, ",wait:4);has("Stop Decrypting",wait:2);hasNot("Disconnect from PS5")
        launch("trouble");has("GarlicSaves has a problem",wait:90);shot("j3-trouble",after:2);for one in ["Upload to GarlicSaves stopped","tried 5 times","Resume"] {has(one,wait:3)}
        launch("connected");has("Your PS5 is still connected",wait:90);shot("j4-bar",after:3)
        launch("connected",["-narrow"]);has("Your PS5 is still connected",wait:90);shot("j5-narrow",after:3)
        launch("work");has("Decrypting 4 Saves",wait:90);tap("Details",wait:6);shot("j6-several",after:2)
    }

    /// What happened with the PS5, in the same words and rows as everywhere else.
    func testStory() {
        launch("connecting");has("Waiting for your PS5 to accept",wait:90);tap("Details",wait:6);shot("st1-connecting",after:2);for one in ["Checked GarlicSaves","4 jobs waiting","Secure connection ready","Copy Log"] {has(one,wait:3)};hasNot("[PS5]")
        launch("copying");has("Importing Your Saves",wait:90);tap("Details",wait:6);shot("st2-copying",after:2);for one in ["Your PS5 accepted","List of saves received","14 games","Importing Kingdom Come"] {has(one,wait:3)}
        launch("steps");has("Continue on Your PS5",wait:90);bringDetails();shot("st3-steps",after:1)
        launch("getproblem");has("Import from PS5",wait:90);tap("Details",wait:6);shot("st4-problem",after:2)
        launch("connectedwork");has("Decrypting Your Save",wait:90);tap("Details",wait:6);shot("st5-decrypting",after:2);has("Uploaded to GarlicSaves",wait:4)
    }
    func bringDetails() {app.swipeUp();Thread.sleep(forTimeInterval:1);tap("Details",wait:6);app.swipeUp();Thread.sleep(forTimeInterval:1)}
    /// A backup of somebody else comes in and is signed for the user of the PS5 on its way there.
    func foreign(_ shots:String,region:Bool=false,more:[String]=[]) {
        launch("covers",["-chain"]+more)
        tap("Get Saves",wait:90);_=starts("Import from PS5",wait:30);tap("Connect",wait:20);has("Pick Your Games",wait:60)
        let games=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH 'PPSA12345'"));_=games.firstMatch.waitForExistence(timeout:15)
        games.allElementsBoundByIndex.filter{$0.frame.real}.last?.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();Thread.sleep(forTimeInterval:1)
        app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}.last?.tap()
        has("PPSA99999",wait:60);Thread.sleep(forTimeInterval:3);leavePS5();has("Saves Imported",wait:60);tap("Later",wait:10);Thread.sleep(forTimeInterval:1)
        tap("Get Saves",wait:8);_=starts("Import from Cloud",wait:8);if region {tap("Close",wait:5);tell(0,"region");tap("Get Saves",wait:8);_=starts("Import from Cloud",wait:8);has("2 backups",wait:60);row("PPSA12346")} else {has("1 backup",wait:60)};shot(shots+"-cloud");hold(0.4);tapWide("Import");has("Imported from Cloud",wait:60);tap("Show the Game",wait:5);has("From another account",wait:10);shot(shots,after:2)
    }
    /// From "Upload to PS5" until the PS5 has it.
    func sendForeign(_ shots:String,_ words:String) {
        has("signed for ",wait:8);has("your own saves of this game",wait:3);has("Account",wait:3);shot(shots+"-review",after:1);tapWide("Upload to PS5")
        has("Preparing Your Saves",wait:20);has(words,wait:20);has("stay unchanged",wait:4);shot(shots+"-preparing",after:1)
        has("Your Saves Are on Your PS5",wait:260);shot(shots+"-sent",after:1);tap("Done",wait:6);Thread.sleep(forTimeInterval:2);shot(shots+"-after",after:1)
        heard("log Work: Deleted",wait:5);note(jobs("WRONG")==0 ? "ok nothing wrong on the server" : "WRONG on the server");note(temporary().isEmpty ? "ok no temporary files" : "LEFT \(temporary())")
    }
    func testForeign() {
        foreign("u1-game");tap("Upload to PS5",wait:8);sendForeign("u2","Re-signing for");server("  resign",1);note(files("Encrypted").isEmpty ? "ok nothing left in Files" : "LEFT \(files("Encrypted"))")
        has("Uploaded to PS5",wait:2)
    }
    /// The PS5 has the game from another region.
    func testForeignRegion() {
        foreign("w1-game",region:true);tap("Upload to PS5",wait:8);has("another version of the game",wait:12);has("PPSA12345",wait:3);has("A Save From",wait:8);has("Pick a save from your own region first",wait:3);shot("w1b-key",after:1);_=starts("Choose a Save",wait:5);shot("w1c-key",after:1)
        if let one=flat().last(where:{$0.elementType == .button && $0.label.contains("Day 12") && $0.frame.real && $0.frame.width<300})?.frame {press(at:CGPoint(x:one.midX,y:one.midY));note("took a save for its key")} else {tap("Import from Community",wait:4);has("Only its key",wait:8);row("Start of Kuttenberg")}
        Thread.sleep(forTimeInterval:3);shot("w1d-known",after:1);sendForeign("w2","crypting");server("  encrypt PPSA12345",1);has("Uploaded to PS5",wait:2)
    }
    func testForeignEdits() {
        foreign("v1-game")
        // The first one is the date, the one below it the save.
        if let one=flat().filter({$0.elementType == .button && $0.label.hasPrefix("More for ") && $0.frame.real}).max(by:{$0.frame.midY<$1.frame.midY})?.frame {press(at:CGPoint(x:one.midX,y:one.midY))} else {note("NO MENU")}
        tap("Decrypt",wait:5);allow();has("Decrypt finished",wait:90);Thread.sleep(forTimeInterval:2)
        guard let root=documents()?.appendingPathComponent("Decrypted"),let name=files("Decrypted").first(where:{$0.contains("sdimg_gow1") && $0.hasSuffix("slot.bin")}),var bytes=try? Data(contentsOf:root.appendingPathComponent(name)) else{note("NO SAVE to change \(files("Decrypted"))");return}
        bytes[bytes.count-3]=0x51;try? bytes.write(to:root.appendingPathComponent(name));leave();has("Edited",wait:15);shot("v2-edited",after:1)
        tap("Upload to PS5",wait:10);Thread.sleep(forTimeInterval:2);sendForeign("v3","Encrypting for");hasNot("Edited,");shot("v4-state",after:1)
        // Another edit has to be made ready again.
        bytes[bytes.count-4]=0x52;try? bytes.write(to:root.appendingPathComponent(name));leave();has("Edited",wait:15);tap("Upload to PS5",wait:10);has("signed for ",wait:8);shot("v5-again",after:1)
    }

    /// Every step of putting a shared save in place of one's own.
    /// Taps the last row on screen with these words.
    func row(_ words:String,wait:Double=12) {
        let end=Date().addingTimeInterval(wait)
        while Date()<end {
            if let one=flat().filter({$0.label.contains(words) && $0.frame.real && $0.frame.height<230 && app.frame.contains(CGPoint(x:$0.frame.midX,y:$0.frame.midY)) && $0.elementType != .textField}).map(\.frame).last {
                press(at:CGPoint(x:one.midX,y:one.midY));note("pressed "+words);Thread.sleep(forTimeInterval:2);return
            }
            Thread.sleep(forTimeInterval:0.5)
        }
        note("NOT ON SCREEN "+words)
    }
    func look(for words:String) {
        let field=app.textFields["Search any PS5 game"].firstMatch
        if app.buttons["Clear search"].exists {tap("Clear search",wait:3)}
        guard field.waitForExistence(timeout:8) else{note("MISSING search");return}
        field.tap();keyboard();app.typeText(words+"\n");note("typed "+words);Thread.sleep(forTimeInterval:3)
    }
    func openCommunity() {tap("Get Saves",wait:60);tap("Import from Community",wait:6)}
    func testCommunity() {
        launch("covers",["-slowShare"]);has("Kingdom Come",wait:120);Thread.sleep(forTimeInterval:6)
        openCommunity();has("3 shared saves",wait:30);has("no shared saves",wait:20);has("Pick a game to see its shared saves",wait:3)
        row("Kingdom Come");has("Hardcore, Trosky done",wait:10);has("1.4 GB",wait:10);has("Pick a shared save",wait:4);shot("c2-saves",after:1)
        row("100% complete");Thread.sleep(forTimeInterval:3);hasNot("Downloading");shot("c3-chosen",after:1)
        tap("Prepare for My PS5",wait:5);has("Downloading, ",wait:6);has("Then it is encrypted",wait:2);shot("c3b-downloading",after:2);tap("Stop",wait:5);Thread.sleep(forTimeInterval:2);hasNot("Downloading, ");has("Prepare for My PS5",wait:3);shot("c3c-stopped")
        row("ASTRO BOT");row("All bots rescued");has("You have no copy of your own save",wait:10);has("Download My Save",wait:2);shot("c4-warning",after:1)
        look(for:"kingdom come");has("Other Games",wait:8);row("PPSA21704");has("-2 points",wait:10);row("all shops open");has("changes its region to American",wait:10);shot("c6-region",after:1)
    }
    func testCommunityNarrow() {
        launch("communitysave",["-narrow"]);has("100% complete",wait:120);shot("cn1-save",after:3)
        launch("communitysave",["-twoUsers"]);has("100% complete",wait:120);Thread.sleep(forTimeInterval:3);tap("Prepare for My PS5",wait:5);has("Who Is It For?",wait:8);has("Guest",wait:2);has("has a copy here",wait:2);shot("cu1-who",after:1);tap("Cancel",wait:4);Thread.sleep(forTimeInterval:1);hasNot("Who Is It For?")
        launch("communitysave",["-light"]);has("100% complete",wait:120);shot("cl1-light",after:3)
    }
    /// From the shared save to the PS5, and what really arrives there is in the notes.
    func uploadShared(_ shots:String) {
        tap("Prepare for My PS5",wait:8);allow()
        has("This shared save goes as a whole",wait:120);Thread.sleep(forTimeInterval:3);shot(shots+"-upload",after:1);tapWide("Upload to PS5");has("Your Saves Are on Your PS5",wait:240);shot(shots+"-sent",after:1);tap("Done",wait:8);shot(shots+"-after",after:3)
        note("temporary files "+temporary().joined(separator:", "))
    }
    /// When the edited file changed, and what is in the list of saves.
    func dates(_ word:String) {
        let clock=DateFormatter();clock.dateFormat="HH:mm:ss.SSS"
        if let root=documents()?.appendingPathComponent("Decrypted"),let name=files("Decrypted").first(where:{$0.contains("sdimg_playline0") && $0.hasSuffix("slot.bin")}) {
            var info=stat();stat(root.appendingPathComponent(name).path,&info)
            func time(_ spec:timespec)->String {clock.string(from:Date(timeIntervalSince1970:Double(spec.tv_sec)+Double(spec.tv_nsec)/1e9))}
            note("\(word): written \(time(info.st_mtimespec)), noted \(time(info.st_ctimespec))")
        }
        guard let home=documents()?.deletingLastPathComponent().appendingPathComponent("Library/Application Support/GarlicTransfer") else{return}
        for file in (FileManager.default.enumerator(at:home,includingPropertiesForKeys:nil)?.allObjects as? [URL]) ?? [] where file.pathExtension=="json" {
            guard let data=try? Data(contentsOf:file),let all=try? JSONSerialization.jsonObject(with:data) as? [String:Any],let items=all["items"] as? [[String:Any]] else{continue}
            for item in items {note("\(word): \(item["operation"] ?? "") \(item["state"] ?? "") \(item["slot"] ?? "") \((item["finished"] as? Double).map{clock.string(from:Date(timeIntervalSinceReferenceDate:$0))} ?? "")")}
        }
    }
    /// What is left in the temporary folder of the app.
    func temporary()->[String] {
        guard let home=documents()?.deletingLastPathComponent() else{return ["NO FOLDER"]}
        let all=(try? FileManager.default.contentsOfDirectory(atPath:home.appendingPathComponent("tmp").path)) ?? []
        let staged=(try? FileManager.default.contentsOfDirectory(atPath:home.appendingPathComponent("Library/Application Support/GarlicTransfer/Staging").path)) ?? []
        let cloud=(try? FileManager.default.contentsOfDirectory(atPath:home.appendingPathComponent("Library/Application Support/GarlicTransfer/Cloud").path)) ?? []
        return all+staged.map{"Staging/"+$0}+cloud.map{"Cloud/"+$0}
    }
    func testCommunityChain() {
        launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("cc0-decrypting")
        openCommunity();has("2 shared saves",wait:30);row("PPSA12345");row("100% complete");shot("cc1-chosen",after:3)
        uploadShared("cc2")
    }
    /// The PS5 has a save of this game, but the app has no copy of it.
    func testCommunityOnly() {
        launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("co0-decrypting")
        openCommunity();row("PPSA99999");row("Everything unlocked");has("You have no copy of your own save",wait:30)
        uploadShared("co2")
    }
    func testCommunityImport() {
        launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("ci0-decrypting")
        openCommunity();row("PPSA12345");row("100% complete");Thread.sleep(forTimeInterval:2);tap("Import",wait:8);has("Not on your PS5 yet",wait:60);has("game.whs",wait:30);shot("ci1-imported",after:3)
        tap("Upload to PS5",wait:8);Thread.sleep(forTimeInterval:3);shot("ci2-which",after:1);if flat().contains(where:{$0.label.contains("Which Version?")}) {_=starts("Today",wait:5)}
        has("This shared save goes as a whole",wait:10);shot("ci2-upload",after:2);tapWide("Upload to PS5");has("Your Saves Are on Your PS5",wait:300);tap("Done",wait:8)
        note("temporary files "+temporary().joined(separator:", "))
    }

    // MARK: New in 1.0

    /// The callout below the clock, and the log as a page.
    func testActivity() {
        launch("work");has("Decrypting 4 Saves",wait:90);tap("Hide",wait:6);Thread.sleep(forTimeInterval:1);has("Stop Decrypting",wait:4);shot("ac0-bar")
        tap("Activity",wait:6);has("Show Log",wait:20);has("about ",wait:3);shot("ac1-running",after:2);tap("Stop",wait:5);has("Stop Decrypting?",wait:5);shot("ac2-stop",after:1);tap("Cancel",wait:4)
        launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("ac3-decrypting")
        tap("Activity",wait:8);has("Imported from PS5",wait:6);has("Decrypted today",wait:3);has("Nothing is running",wait:2);shot("ac4-finished",after:1)
        if let line=flat().filter({$0.label.contains("Imported from PS5") && $0.frame.real}).map(\.frame).last {
            let from=app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:line.maxX-30,dy:line.midY)),to=app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:line.maxX-190,dy:line.midY))
            from.press(forDuration:0.05,thenDragTo:to);shot("ac5-slid",after:1);tap("Remove",wait:4);Thread.sleep(forTimeInterval:2);hasNot("Imported from PS5")
        } else {note("NO LINE to slide")}
        tap("Show Log",wait:5);has("Event",wait:6);has("GarlicSaves accepted",wait:4);shot("ac6-log",after:1)
        tap("PS5",wait:4);has("List of saves received",wait:4);shot("ac7-ps5",after:1);tap("Problems",wait:4);shot("ac8-problems",after:1);tap("Everything",wait:4);tap("Event",wait:4);shot("ac9-sorted",after:1);tap("Games",wait:4);has("PPSA12345",wait:6)
    }
    /// Changing the region shows its steps in a window that opens by itself.
    func testRegion() {
        launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("re0-decrypting")
        tap("Region / Re-sign",wait:8);has("Which Region?",wait:8);has("Re-sign ",wait:4);shot("re1-window",after:3)
        _=starts("Type an ID",wait:6);let field=app.textFields["Such as PPSA21881"].firstMatch;if field.waitForExistence(timeout:5) {field.tap();keyboard();app.typeText("PPSA12346\n")} else {note("MISSING field of the ID")}
        Thread.sleep(forTimeInterval:1);if app.switches["I checked this ID"].firstMatch.exists {app.switches["I checked this ID"].firstMatch.switches.firstMatch.tap()};Thread.sleep(forTimeInterval:1);shot("re1b-region",after:1)
        _=starts("Choose a Save",wait:6);shot("re1c-key",after:1);all(["Import from Files","Import from Community","Import from PS5"]);tap("Import from Community",wait:4);has("Only its key is used, so a small one is enough",wait:10);shot("re1d-shared",after:4)
        row("The other region");has("Change Region of",wait:20);Thread.sleep(forTimeInterval:2);shot("re1e-known",after:1)
        _=starts("Change Region of",wait:6);allow();has("Region Changed",wait:90);shot("re3-done",after:1);tap("Done",wait:5)
    }
    /// The windows of an export and an import, as they look while they run.
    func testJobs() {
        launch("exporting");has("Exporting Your Saves",wait:90);shot("jb1-export",after:2);tap("Hide",wait:5);Thread.sleep(forTimeInterval:1);has("Stop Exporting",wait:4);shot("jb2-bar");tap("Show",wait:4);has("Exporting Your Saves",wait:5)
        launch("importing");has("Importing from Files",wait:90);shot("jb3-import",after:2)
        launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("jb4-decrypting")
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:4);menu(0);tap("Export",wait:5);answer("Decrypted Files",wait:4)
        let share=app.otherElements["ActivityListView"].firstMatch;note(share.waitForExistence(timeout:60) || app.navigationBars["UIActivityContentView"].exists ? "ok the share sheet came" : "NO SHARE SHEET");shot("jb5-share",after:2)
    }
    /// The storage page with the temporary files, and questions in the app's own window.
    func testStorage() {
        launch("storage");has("Storage",wait:90);Thread.sleep(forTimeInterval:3);app.swipeUp();has("Temporary Files",wait:20);shot("st1-storage",after:2)
        launch("editor");has("Save",wait:90);shot("st2-editor",after:4)
        launch("delete");has("Nothing on your PS5 is touched",wait:90);shot("st3-delete",after:2)
        launch("sendnow",["-light"]);has("Upload to PS5",wait:90);shot("st4-light",after:4)
        launch("logpage",["-narrow"]);has("Event",wait:90);shot("st5-log",after:3)
        launch("activity",["-narrow"]);has("Show Log",wait:90);shot("st6-activity",after:3)
        launch("connected",["-narrow"]);has("Your PS5 is still connected",wait:90);tap("Show",wait:5);shot("st7-status",after:3)
    }

    // MARK: New in 1.7.0

    /// The menus: short, without grey words, and in the look of the app.
    func testMenus17() {
        launch("game",Self.editors);has("Kuttenberg, main quest",wait:150);Thread.sleep(forTimeInterval:5);shot("m0-game")
        _=starts("Get Saves",wait:6);shot("m1-get",after:1);all(["Import from PS5","Import from Files","Import from Community"]);hasNot("Pick games and copy");away()
        _=starts("Manage",wait:6);shot("m2-manage",after:1);all(["Select Saves","Backup / Restore","Region / Re-sign"]);tap("Delete",wait:3);shot("m3-delete",after:1);all(["What Do You Want to Delete?","Earlier Copies","This Game"]);tap("Cancel",wait:3)
        _=starts("More for Trosky region, day 12",wait:6);shot("m4-save",after:1);all(["Files","Upload to PS5","Restore","Export"]);hasNot("Open in Editor")
        tap("Restore",wait:3);has("Go back to an earlier moment",wait:8);shot("m5-restore",after:1.5);tap("Restore",wait:4);has("As it came from your PS5",wait:5);has("Restore 1 Save",wait:3);shot("m6-ticked",after:1);tap("Cancel",wait:4);tap("Close",wait:4)
        _=starts("More for Playline 3",wait:6);shot("m7-locked",after:1);all(["Decrypt","Details"]);away()
        _=starts("More for Today",wait:6);shot("m8-day",after:1);tap("Export",wait:4);shot("m9-export",after:1);all(["Originals from PS5","Decrypted Files","Encrypted Saves"]);tap("Cancel",wait:3)
        _=starts("More for Trosky region, day 12",wait:6);tap("Files",wait:4);has("autosave372.whs",wait:6);tap("More",wait:4);shot("n0-files",after:1);all(["Select Files","Show in Files","Details"]);away();tap("All Saves",wait:5)
        if let one=bring("Trosky region, day 12") {press(at:CGPoint(x:one.midX,y:one.midY),1.2);shot("n1-hold",after:1);away()}
        launch("covers");has("Kingdom Come",wait:60);Thread.sleep(forTimeInterval:5);tap("Sort",wait:5);shot("n2-sort",after:1);away()
        tap("Select",wait:5);kingdom.tap();Thread.sleep(forTimeInterval:1);tap("Export",wait:4);shot("n3-selected",after:1);away();tap("Done",wait:4)
        launch("covers",["-narrow"]);has("Kingdom Come",wait:60);Thread.sleep(forTimeInterval:5);shot("n4-narrow");tap("More",wait:4);shot("n5-top",after:1);away()
    }
    /// An edited save, seen from the editor: saved, exported and on its way to the PS5.
    func testEditor17() {
        editor();hasNot("Upload to PS5");tap("Export",wait:5);shot("e0-export",after:1);has("Export This File",wait:3);away()
        _=starts("Hero",wait:4);Thread.sleep(forTimeInterval:1);open(box:"Gold");app.typeText("4321");away2();shot("e1-changed",after:1);_=starts("Save ",wait:4);Thread.sleep(forTimeInterval:3);shot("e2-saved",after:1);has("Upload to PS5",wait:5)
        tap("Max All, Attributes",wait:4);Thread.sleep(forTimeInterval:1);shot("e3-max");undo();_=starts("Items",wait:4);Thread.sleep(forTimeInterval:2);shot("e4-items");_=starts("Max All",wait:4);shot("e5-maxmenu",after:1);undo()
        _=starts("Gear",wait:4);Thread.sleep(forTimeInterval:2);shot("e6-gear");
        // The page behind it has the same button, further down.
        if let one=flat().filter({$0.elementType == .button && $0.label=="Upload to PS5" && $0.frame.real}).min(by:{$0.frame.midY<$1.frame.midY})?.frame {press(at:CGPoint(x:one.midX,y:one.midY));note("pressed Upload to PS5")} else {note("MISSING Upload to PS5")}
        has("Uploaded Together",wait:12);shot("e8-upload",after:1)
    }
    /// Jobs of two kinds, an export beside them, and an import that waits for the running job.
    func testQueue() {
        tell(1,"slow");launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("q0-decrypting");put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:4);tell(45,"slow");dates("before")
        menu(0);tap("Export",wait:5);answer("Encrypted Save",wait:4);Thread.sleep(forTimeInterval:1);has("Encrypting",wait:5);shot("q1-encrypting")
        // Its save is taken. Another one is not.
        _=starts("Manage",wait:5);shot("q2-manage",after:1);tap("Region / Re-sign",wait:4);has("Who Is It For?",wait:8);shot("q3-sign",after:1)
        if app.textFields["16-character Account ID"].firstMatch.exists==false {if let one=flat().last(where:{$0.elementType == .button && $0.label.contains("The Same User as Now") || $0.label=="Moo"})?.frame {press(at:CGPoint(x:one.midX,y:one.midY));Thread.sleep(forTimeInterval:1);_=starts("Another Account",wait:4)} else {note("NO ACCOUNT")}}
        let field=app.textFields["16-character Account ID"].firstMatch;if field.waitForExistence(timeout:5) {field.tap();keyboard();app.typeText("0123456789abcdef\n")} else {note("MISSING account field")}
        Thread.sleep(forTimeInterval:1);shot("q4-sign",after:1);_=starts("Re-sign ",wait:5);Thread.sleep(forTimeInterval:3);shot("q5-both");if app.buttons["Hide"].firstMatch.exists {tap("Hide",wait:3)};Thread.sleep(forTimeInterval:3)
        tap("Activity",wait:6);has("Now",wait:6);shot("q6-activity",after:1);away();Thread.sleep(forTimeInterval:1)
        // An export does not wait for GarlicSaves.
        menu(1);tap("Export",wait:5);answer("Decrypted Files",wait:4);let share=app.otherElements["ActivityListView"].firstMatch;note(share.waitForExistence(timeout:20) || app.navigationBars["UIActivityContentView"].exists ? "ok the share sheet came while a job runs" : "NO SHARE SHEET");shot("q7-share",after:1)
        if app.buttons["Close"].firstMatch.exists {tap("Close",wait:3)} else {app.coordinate(withNormalizedOffset:CGVector(dx:0.03,dy:0.5)).tap()};Thread.sleep(forTimeInterval:2);dates("running");tell(1,"slow")
        let share2=app.otherElements["ActivityListView"].firstMatch;note(share2.waitForExistence(timeout:120) ? "ok one more share sheet, the encrypted save" : "NO SHARE SHEET for the encrypted save");shot("q8-encrypted",after:1)
        app.coordinate(withNormalizedOffset:CGVector(dx:0.03,dy:0.5)).tap();has("2 saves",wait:120);Thread.sleep(forTimeInterval:4);shot("q9-finished",after:1);dates("after");has("ready to upload",wait:3);server(" encrypt PPSA12345",2)
        note(jobs("WRONG")==0 ? "ok nothing wrong on the server" : "WRONG on the server");note(temporary().isEmpty ? "ok no temporary files" : "LEFT \(temporary())")
    }
    /// The same with fewer pauses, so that the windows and the share sheet come and go at the same time. What is ready has to stay ready.
    func testQueueFast() {
        tell(1,"slow");launch("covers",["-chain"]);tap("Get Saves",wait:120);getAll("qf0-decrypting");put([0xA2,0x30,0,0],[0x9F,0x86,0x01,0]);leave()
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:4);tell(25,"slow");dates("edited");menu(0);tap("Export",wait:5);answer("Encrypted Save",wait:4);Thread.sleep(forTimeInterval:1)
        _=starts("Manage",wait:5);tap("Region / Re-sign",wait:4);has("Who Is It For?",wait:8)
        if app.textFields["16-character Account ID"].firstMatch.exists==false {if let one=flat().last(where:{$0.elementType == .button && $0.label.contains("The Same User as Now") || $0.label=="Moo"})?.frame {press(at:CGPoint(x:one.midX,y:one.midY));Thread.sleep(forTimeInterval:1);_=starts("Another Account",wait:4)} else {note("NO ACCOUNT")}}
        let field=app.textFields["16-character Account ID"].firstMatch;if field.waitForExistence(timeout:5) {field.tap();keyboard();app.typeText("0123456789abcdef\n")} else {note("MISSING account field")}
        Thread.sleep(forTimeInterval:1);_=starts("Re-sign ",wait:5);Thread.sleep(forTimeInterval:3);if app.buttons["Hide"].firstMatch.exists {tap("Hide",wait:3)}
        tap("Activity",wait:6);Thread.sleep(forTimeInterval:5);shot("qf1-activity");dates("first");away();Thread.sleep(forTimeInterval:3);shot("qf2-away");if app.buttons["Close"].firstMatch.exists {tap("Close",wait:3)};tell(1,"slow")
        for turn in 1...4 {Thread.sleep(forTimeInterval:turn==1 ? 3 : 8);shot("qf3-after\(turn)");dates("turn \(turn)");note(flat().contains{$0.label.contains("ready to upload") && $0.label.contains("Decrypted")} ? "ok still ready" : "NOT READY any more")}
    }
    /// The PS5 is still connected after an import. An upload waits until it is free, and then asks.
    func testQueueUpload() {
        tell(1,"slow");launch("covers",["-chain"]);tap("Get Saves",wait:120);_=starts("Import from PS5",wait:30);tap("Connect",wait:20);has("Pick Your Games",wait:60)
        let games=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH 'PPSA12345'"));_=games.firstMatch.waitForExistence(timeout:15)
        games.allElementsBoundByIndex.filter{$0.frame.real}.last?.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap();Thread.sleep(forTimeInterval:1)
        app.buttons.matching(NSPredicate(format:"label == 'Import'")).allElementsBoundByIndex.filter{$0.isEnabled && $0.isHittable}.last?.tap();has("PPSA99999",wait:60);Thread.sleep(forTimeInterval:2);tap("Close",wait:8);Thread.sleep(forTimeInterval:2)
        _=starts("PPSA12345",wait:10);Thread.sleep(forTimeInterval:3);tap("Upload to PS5",wait:8);has("Upload After the Import?",wait:8);shot("r1-ask",after:1);answer("Add to the Queue")
        tap("Activity",wait:6);has("After the import, asks you first",wait:6);shot("r2-next",after:1);away()
        _=starts("Show",wait:5);Thread.sleep(forTimeInterval:1);tapWide("Disconnect",last:true);has("Disconnect from PS5?",wait:8);answer("Disconnect",wait:8)
        Thread.sleep(forTimeInterval:6);shot("r3-free",after:1);if app.buttons["Later"].firstMatch.exists {tap("Later",wait:2)}
        has("Your PS5 is ready to receive these saves",wait:40);shot("r4-window",after:1);tapWide("Upload to PS5");has("Your Saves Are on Your PS5",wait:240);shot("r5-sent",after:1);heard("said goodbye: 0");tap("Done",wait:6)
        tap("Activity",wait:6);hasNot("asks you first");shot("r6-activity",after:1)
    }
    /// The changed pages and windows, once each.
    func testScreens17() {
        pictures(["covers","game","queue","getting","work","connectedwork","trouble","restore","restoreplain","region","resign","encrypt","dashboard","pick","sendnow","activity","failed","editor","bar","paused"],wait:9)
        pictures(["game","queue","restore","region"],["-light"],"l",wait:9);pictures(["game","queue","restore","region","editor"],["-narrow"],"n",wait:9)
    }

    // MARK: Pictures of every screen


    func pictures(_ screens:[String],_ more:[String]=[],_ before:String="p",wait:Double=11) {
        for screen in screens {
            launch(screen,more);_=app.wait(for:.runningForeground,timeout:30)
            shot(before+"-"+screen,after:wait)
        }
    }
    func testScreensGame() {
        pictures(["restore","restoreplain","pick"],wait:28);pictures(["connectedwork","restore"],["-light"],"l",wait:28)
        pictures(["covers","game","gameold","connected","trouble"],["-narrow"],"n",wait:28);pictures(["list"],["-narrow","-gamesAsList","YES"],"n",wait:28)
        for screen in ["covers","game","connected"] {launch(screen);XCUIDevice.shared.orientation = .portrait;shot("t-"+screen,after:28)}
        XCUIDevice.shared.orientation = .landscapeLeft
    }
    func testScreensNarrow() {
        pictures(["covers","select","game","dashboard","sendmany","setup"],["-narrow"],"n");pictures(["list","selectlist"],["-narrow","-gamesAsList","YES"],"n")
    }
    func testScreensNew() {
        pictures(["covers","select","game","gameold","sendmany","stepsmany","sendingmany","setup","dashboard","steps","copying","work"]);pictures(["list","selectlist"],["-gamesAsList","YES"])
        pictures(["select","dashboard","sendmany","stepsmany","game"],["-light"],"l");pictures(["list","selectlist"],["-gamesAsList","YES","-light"],"l")
    }
    func testScreensA() {pictures(["covers","game","gameold","connecting","power","pick","pickcovers","pickmore","copying","closing","arrived","getproblem","bar","waitbar","send","sendnow","sendold","getting"]);pictures(["list"],["-gamesAsList","YES"])}
    func testScreensB() {pictures(["steps","sending","sent","dashboard","finished","problem","work","worked","failed","paused","activity","community","communitysave","region","encrypt","facts","resign","delete","editor"])}
    func testScreensC() {pictures(["start","garlic","accounts","console","settings","icons","storage","about","log","credits","legal","privacy","terms","background","themes","custom","textsize","findid"])}
    func testScreensLight() {pictures(["game","facts","covers"],["-light"],"l")}
    /// Back to all games, before and after a visit to the home screen.
    func testBack() {
        launch("game")
        has("Trosky region",wait:90);Thread.sleep(forTimeInterval:8)
        tap("Games",wait:8);shot("i0-games",after:3);has("Last Saved",wait:5);hasNot("Manage")
        openKingdom();has("Manage");hasNot("Current Copies")
        XCUIDevice.shared.press(.home);Thread.sleep(forTimeInterval:3);app.activate();Thread.sleep(forTimeInterval:8);shot("i1-back")
        note("button at \(app.buttons["Games"].firstMatch.frame), window \(app.frame), \(app.buttons.matching(identifier:"Games").count) of them, can be pressed \(app.buttons["Games"].firstMatch.isHittable)")
        tap("Games",wait:8);shot("i2-games",after:3);has("Last Saved",wait:5)
        tap("Activity",wait:6);shot("i4-activity",after:3)
        tap("Games",wait:8);shot("i5-games",after:3);has("Last Saved",wait:5)
    }
}
extension CGRect {
    /// An element that is just going away says it is somewhere in infinity.
    var real:Bool {!isEmpty && midX.isFinite && midY.isFinite}
}
