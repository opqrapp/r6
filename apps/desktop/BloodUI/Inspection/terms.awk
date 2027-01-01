# The first name in a tagged glossary row is the inspector's display name.
BEGIN {
    FS = "[|]"
    print "namespace outline\n\n@derive(Copy, Eq)\npriv enum UITerm {"
}
/<!-- ui:/ {
    if ($2 !~ /^ [*][*].+[*][*] <!-- ui:[A-Z][A-Za-z0-9]* --> $/) {
        print "Invalid glossary row at line " NR > "/dev/stderr"
        exit 1
    }
    key = name = $2
    sub(/^.*<!-- ui:/, "", key)
    sub(/ --> $/, "", key)
    sub(/^ [*][*]/, "", name)
    sub(/( \/ |[*][*]).*$/, "", name)
    if (!length(name) || name ~ /[\\"$[:cntrl:]]/ || key in seen || name in labels) {
        print "Duplicate or unsafe glossary entry at line " NR > "/dev/stderr"
        exit 1
    }
    seen[key] = labels[name] = 1
    print "    " key ","
    cases[++count] = "        ." key " => \"" name "\""
}
END {
    if (!count) exit 1
    print "}\n\npriv fn ui_term_name(term: UITerm) -> str {\n    match term {"
    for (i = 1; i <= count; i++) print cases[i]
    print "    }\n}"
}
