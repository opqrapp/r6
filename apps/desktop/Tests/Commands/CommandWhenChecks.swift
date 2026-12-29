import Foundation

func checkCommandWhen() {
    let context = [
        "editorTextFocus": "true", "editorReadonly": "false", "editorHasSelection": "true",
        "editorLangId": "swift", "resourceExtname": ".MD", "activePanel": "검색 패널",
        "workspaceFolderCount": "0", "activeEditorGroupIndex": "2", "activeViewlet": "",
        "isWeb": "false", "isMac": "true"
    ]
    func matches(_ text: String) -> Bool { parsedWhen(text).matches(context) }

    precondition(parsedWhen("").matches([:]) && matches("  \t\n"))
    precondition(matches("true") && !matches("false") && matches("!false"))
    precondition(matches("editorTextFocus && !editorReadonly"))
    precondition(matches("isMac || isWeb && editorReadonly"))
    precondition(!matches("(isMac || isWeb) && editorReadonly"))
    precondition(matches("!(isWeb||editorReadonly)&&editorHasSelection"))
    precondition(matches("!canEdit && !activeViewlet && !workspaceFolderCount"))
    precondition(!matches("editorReadonly || isWeb || !editorTextFocus"))
    precondition(matches("editorLangId == swift && activePanel == '검색 패널'"))
    precondition(matches("resourceExtname === .MD && editorLangId !== 'Swift'"))
    precondition(matches("editorReadonly == false && editorTextFocus != false"))
    precondition(matches("editorLangId == true && editorLangId != 'true'"))
    precondition(matches("activeViewlet == '' && canEdit != ''"))
    precondition(parsedWhen(#"activePanel == 'Jane\'s \\ panel'"#).matches(["activePanel": "Jane's \\ panel"]))
    precondition(matches("activeEditorGroupIndex >= 2 && activeEditorGroupIndex <= 2"))
    precondition(matches("activeEditorGroupIndex > 1.5 && workspaceFolderCount < 1"))
    precondition(!matches("activeEditorGroupIndex > 2 || activeEditorGroupIndex < 2"))
    precondition(!matches("editorLangId > 1 || multipleEditorGroups <= 1"))
    precondition(!parsedWhen("workspaceFolderCount > 0").matches(["workspaceFolderCount": "inf"]))

    let reusable = parsedWhen("editorTextFocus && !editorReadonly")
    precondition(reusable == parsedWhen("editorTextFocus && (!editorReadonly)"))
    precondition(reusable.matches(context) && !reusable.matches(["editorTextFocus": "false"]))
    for key in CommandWhen.keys {
        precondition(parsedWhen(key).matches([key: "true"]))
        precondition(!parsedWhen(key).matches([key: "false"]))
    }
    checkWhenPatterns(context)
    checkWhenErrors()
    print("단축키 조건식의 우선순위·문자열·숫자·정규식·입력 제한 검사 통과")
}

private func parsedWhen(_ text: String) -> CommandWhen {
    do {
        return try CommandWhen(text)
    } catch {
        preconditionFailure("조건식 \(text) 파싱 실패 \(error.localizedDescription)")
    }
}

private func checkWhenPatterns(_ context: [String: String]) {
    let insensitive = parsedWhen(#"resourceExtname =~ /^\.md$/i"#)
    let sensitive = parsedWhen(#"resourceExtname =~ /^\.md$/"#)
    precondition(insensitive.matches(context) && !sensitive.matches(context))
    precondition(insensitive == parsedWhen(#"resourceExtname=~/^\.md$/i"#) && insensitive != sensitive)
    precondition(parsedWhen("!(editorLangId =~ /^(json|markdown)$/) && isMac").matches(context))
    precondition(parsedWhen("editorLangId =~ /^sw.*/ && activePanel =~ /검색/").matches(context))
    precondition(parsedWhen(#"activePanel =~ /^a\/b$/"#).matches(["activePanel": "a/b"]))
    precondition(parsedWhen(#"activeEditorGroupIndex =~ /^\d+$/"#).matches(context))
    precondition(parsedWhen("editorLangId =~ /^[a-z0-9+#]+$/").matches(["editorLangId": "c++"]))
    precondition(parsedWhen("editorLangId =~ /^[[:alpha:]+]+$/").matches(["editorLangId": "c++"]))
    precondition(parsedWhen(#"activePanel =~ /^[\]+?(){}]+$/"#).matches(["activePanel": "]+?(){}"]))
    precondition(parsedWhen("activePanel =~ /^[]+]+$/").matches(["activePanel": "]+"]))
    precondition(parsedWhen(#"activePanel =~ /^\)+$/"#).matches(["activePanel": "))"]))
    precondition(!parsedWhen("activeEditor =~ /.*/").matches(context))
    precondition(!parsedWhen("activePanel =~ /a/").matches(["activePanel": String(repeating: "a", count: 513)]))
}

private func checkWhenErrors() {
    let bad = [
        "unknownKey", "true || fake", "editorTextFocus &&", "|| isWeb", "(isMac", "isMac)", "()",
        "editorTextFocus | isMac", "isMac isWeb", "!!isWeb", "editorLangId = swift", "editorLangId ==",
        "activePanel == '열림", "editorLangId == \"swift\"", "activeEditorGroupIndex >",
        "workspaceFolderCount >= NaN", "activeEditorGroupIndex <= '2'", "activeEditorGroupIndex > 1e309",
        "editorLangId =~ word", "editorLangId =~ /swift", "editorLangId =~ /swift/g", "editorLangId =~ /[/",
        "editorLangId =~ /(a+)+$/", "editorLangId =~ /(a|aa)*/", "editorLangId =~ /(?=a)/",
        #"editorLangId =~ /[\]+]+a*/"#, "editorLangId =~ /([+])*/", "editorLangId =~ /[^]+](a)*/",
        "editorLangId =~ /[[a]]+b+/", "editorLangId =~ /[[:alpha:]]+(a)*/",
        #"editorLangId =~ /(a)\1/"#, "editorLangId =~ /a{10000}/", "editorLangId =~ /.*.*/",
        "editorLangId =~ /" + String(repeating: "a", count: 129) + "/",
        String(repeating: "(", count: 17) + "true" + String(repeating: ")", count: 17),
        String(repeating: "!", count: 100_000)
    ]
    for text in bad {
        do {
            _ = try CommandWhen(text)
            preconditionFailure("잘못된 조건식을 허용했습니다. \(text.prefix(80))")
        } catch {
            precondition(error.localizedDescription.contains("조건식"))
        }
    }
    let deepest = String(repeating: "(", count: 16) + "true" + String(repeating: ")", count: 16)
    precondition(parsedWhen(deepest).matches([:]))
    let many = String(repeating: "true||", count: 170) + "true"
    precondition(many.utf8.count == 1024 && parsedWhen(many).matches([:]))
}
