# Reads one page and checks that it is well-formed XML. "yq -p xml" does not: it
# accepts unclosed and mismatched tags. Prints "E<TAB>element" for each start
# tag and "A<TAB>element<TAB>attribute<TAB>value" for each attribute, in
# document order. Exits 1 with a message on the first error.

BEGIN {
  RS = "^$"
  NAME = "[A-Za-z_][A-Za-z0-9_.:-]*"
  WS = "[ \t\r\n]"
}

function bad(message) {
  printf "not well-formed: %s at: %s\n", message, substr(s, 1, 60) >"/dev/stderr"
  failed = 1
  exit 1
}

function eat(re) {
  if (!match(s, "^(" re ")"))
    return 0
  token = substr(s, 1, RLENGTH)
  s = substr(s, RLENGTH + 1)
  return 1
}

# No "&" but that of a reference XML knows without a DTD.
function references(text) {
  gsub(/&(amp|lt|gt|quot|apos|#[0-9]+|#x[0-9A-Fa-f]+);/, "", text)
  if (index(text, "&"))
    bad("bare or unknown reference")
}

{
  s = $0
  depth = roots = 0
  while (s != "") {
    if (eat("<!--([^-]|-[^-])*-->") || eat("<[?]([^?]|[?]+[^?>])*[?]+>"))
      continue
    if (!roots && eat("<![Dd][Oo][Cc][Tt][Yy][Pp][Ee][^<>]*>"))
      continue
    if (eat("</" NAME WS "*>")) {
      name = substr(token, 3, length(token) - 3)
      sub(WS "+$", "", name)
      if (!depth || stack[depth] != name)
        bad("unexpected </" name ">")
      depth--
      continue
    }
    if (eat("<" NAME)) {
      name = substr(token, 2)
      if (!depth && roots++)
        bad("a second root element")
      print "E\t" name
      split("", seen)
      while (eat(WS "+" NAME WS "*=" WS "*(\"[^<\"]*\"|'[^<']*')")) {
        attribute = token
        sub("^" WS "+", "", attribute)
        value = attribute
        sub(WS "*=.*", "", attribute)
        sub("^[^=]*=" WS "*", "", value)
        value = substr(value, 2, length(value) - 2)
        references(value)
        if (attribute in seen)
          bad("repeated attribute " attribute)
        seen[attribute] = 1
        gsub(/[\t\r\n]/, " ", value)
        print "A\t" name "\t" attribute "\t" value
      }
      if (!eat(WS "*/?>"))
        bad("malformed start tag <" name ">")
      if (token !~ /\/>$/)
        stack[++depth] = name
      continue
    }
    if (!eat("[^<]+"))
      bad("unexpected \"<\"")
    if (!depth && token !~ ("^" WS "*$"))
      bad("text outside the root element")
    references(token)
  }
  if (depth)
    bad("<" stack[depth] "> is not closed")
  if (!roots)
    bad("no element")
}

END {
  if (!failed && NR != 1) {
    print "not well-formed: empty page" >"/dev/stderr"
    exit 1
  }
}
