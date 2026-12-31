# Both native enum tables generate a Blood enum and checked ABI conversions.
BEGIN {
    prefix = store ? "HGStore" : "HG"
    kind = store ? "StoreOp" : "CommandOp"
    fn = store ? "store" : "command"
    print "namespace outline\n\n@derive(Copy, Eq)\npriv enum " kind " {"
}
/^typedef NS_ENUM/ { in_enum = 1; next }
/^};/ { in_enum = 0; next }
!in_enum || /^[[:space:]]*(\/\/.*)?$/ { next }
{
    if ($0 !~ ("^[[:space:]]+" prefix "[A-Za-z0-9]+ = [0-9]+,$")) {
        print "Unexpected enum entry: " $0 > "/dev/stderr"
        exit 1
    }
    name = substr($1, length(prefix) + 1)
    code = $3 + 0
    if (name in used || code in names) {
        print "Duplicate " kind " entry: " $0 > "/dev/stderr"
        exit 1
    }
    used[name] = 1
    names[code] = name
    codes[++count] = code
    print "    " name ","
}
END {
    if (in_enum || !count || (!store && names[0] != "Idle")) exit 1
    print "}\n\npriv fn " fn "_op(code: u64) -> Option<" kind "> {\n    match code {"
    for (i = 1; i <= count; i++) {
        code = codes[i]
        print "        " code " => .Some(." names[code] ")"
    }
    print "        _ => .None\n    }\n}"
    print "\npriv fn " fn "_code(op: " kind ") -> u64 {\n    match op {"
    for (i = 1; i <= count; i++) {
        code = codes[i]
        print "        ." names[code] " => " code
    }
    print "    }\n}"
}
