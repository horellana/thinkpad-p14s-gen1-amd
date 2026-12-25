# The part of GitHub's expression language that workflows of this repository
# use: contexts, literals, ! && || == != < > <= >=, parentheses and the
# functions success, failure, always, cancelled, contains, startsWith,
# endsWith, format, join and toJSON. Anything else is an error, so that a test
# never passes on an expression it did not understand.
def tokens:
  [ scan("'(?:[^']|'')*'|&&|\\|\\||==|!=|<=|>=|[!<>()\\[\\],.*]|[0-9]+(?:\\.[0-9]+)?|[A-Za-z_][A-Za-z0-9_-]*|[^ \\t\\r\\n]") ];

def truthy: . != null and . != false and . != "" and . != 0;
def text:
  if . == null then "" elif type == "string" then . else tojson end;
def number:
  if . == null or . == false or . == "" then 0 elif . == true then 1
  elif type == "number" then . else (tonumber? // nan) end;
def same($a; $b):
  if ($a | type) == "string" and ($b | type) == "string"
  then ($a | ascii_downcase) == ($b | ascii_downcase)
  elif ($a | type) == ($b | type) then $a == $b
  else ($a | number) == ($b | number) end;
def prop($v; $k):
  if ($v | type) == "object" then
    ($v | to_entries
     | map(select((.key | ascii_downcase) == ($k | ascii_downcase))))
    | if length > 0 then .[0].value else null end
  elif ($v | type) == "array" and ($k | type) == "number" then $v[$k]
  elif ($v | type) == "array" then [ $v[] | prop(.; $k) ]
  else null end;

def call($name; $args; $ctx):
  ($name | ascii_downcase) as $n
  | if $n == "success" then $ctx.status.success
    elif $n == "failure" then $ctx.status.failure
    elif $n == "always" then true
    elif $n == "cancelled" then false
    elif $n == "contains" then
      if ($args[0] | type) == "array"
      then any($args[0][]; same(.; $args[1]))
      else ($args[0] | text | ascii_downcase
            | contains($args[1] | text | ascii_downcase)) end
    elif $n == "startswith" then
      ($args[0] | text | ascii_downcase
       | startswith($args[1] | text | ascii_downcase))
    elif $n == "endswith" then
      ($args[0] | text | ascii_downcase
       | endswith($args[1] | text | ascii_downcase))
    elif $n == "format" then
      reduce range(1; $args | length) as $i
        ($args[0]; split("{\($i - 1)}") | join($args[$i] | text))
    elif $n == "join" then
      ($args[0] | if type == "array" then map(text) else [text] end
       | join($args[1] // ","))
    elif $n == "tojson" then ($args[0] | tojson)
    else error("unsupported function: \($name)") end;

# Each parser takes and returns {t: tokens, i: position, v: value}.
def peek: .t[.i];
def next: .i += 1;
def expect($tok):
  if peek == $tok then next else error("expected \($tok), found \(peek)") end;

def parse_or($ctx):
  def parse_primary:
    peek as $tok
    | if $tok == null then error("unexpected end of expression")
      elif $tok == "(" then next | parse_or($ctx) | expect(")")
      elif $tok == "!" then
        next | parse_primary | .v = (.v | truthy | not)
      elif ($tok | startswith("'")) then
        next | .v = ($tok[1:-1] | gsub("''"; "'"))
      elif ($tok | test("^[0-9]")) then next | .v = ($tok | tonumber)
      elif $tok == "true" or $tok == "false" then
        next | .v = ($tok == "true")
      elif $tok == "null" then next | .v = null
      elif ($tok | test("^[A-Za-z_]")) then
        next
        | if peek == "(" then
            def args:
              if peek == ")" then next
              else . as $s | parse_or($ctx) as $p
                | $p | .args = ($s.args + [$p.v])
                | if peek == "," then next | args else expect(")") end
              end;
            . as $before | next | .args = [] | args
            | .v = call($tok; .args; $ctx) | .args = $before.args
          else
            if ["github", "runner", "vars", "secrets", "env", "needs",
                "steps", "job"] | index($tok) == null
            then error("unknown context: \($tok)")
            else .v = $ctx[$tok] end
          end
      else error("unsupported token: \($tok)") end;
  def parse_postfix:
    def more:
      if peek == "." then
        next | peek as $k | .v as $v
        | next
        | .v = (if $k == "*"
                then ($v | if type == "object" then [.[]] else . // [] end)
                else prop($v; $k) end)
        | more
      elif peek == "[" then
        .v as $v | next | parse_or($ctx) | .v as $k | expect("]")
        | .v = prop($v; $k) | more
      else . end;
    if peek == "!" then next | parse_postfix | .v = (.v | truthy | not)
    else parse_primary | more end;
  def parse_cmp:
    def more:
      peek as $op
      | if ["==", "!=", "<", ">", "<=", ">="] | index($op) != null then
          .v as $a | next | parse_postfix | .v as $b
          | .v = (if $op == "==" then same($a; $b)
                  elif $op == "!=" then same($a; $b) | not
                  elif $op == "<" then ($a | number) < ($b | number)
                  elif $op == ">" then ($a | number) > ($b | number)
                  elif $op == "<=" then ($a | number) <= ($b | number)
                  else ($a | number) >= ($b | number) end)
          | more
        else . end;
    parse_postfix | more;
  def parse_and:
    def more:
      if peek == "&&" then
        .v as $a | next | parse_cmp
        | (if ($a | truthy) then . else .v = $a end) | more
      else . end;
    parse_cmp | more;
  def more:
    if peek == "||" then
      .v as $a | next | parse_and
      | (if ($a | truthy) then .v = $a else . end) | more
    else . end;
  parse_and | more;

def evaluate($ctx):
  . as $source
  | {t: tokens, i: 0, v: null, args: []} | parse_or($ctx)
  | if .i < (.t | length) then error("cannot read: \($source)") else .v end;

# A string with ${{ }} expressions in it, as the runner fills it in.
def interpolate($ctx):
  if type != "string" then text
  else
    gsub("\\$\\{\\{(?<e>(?:'[^']*'|[^'}]|\\}(?!\\}))*)\\}\\}";
      .e | evaluate($ctx) | text)
  end;

# The value of an "if:", with success() implied unless a status function is
# named.
def condition($ctx):
  (if . == null then "success()" else tostring end
   | gsub("^\\s*\\$\\{\\{|\\}\\}\\s*$"; "")) as $e
  | ($e | evaluate($ctx) | truthy) as $value
  | if ($e | test("(success|failure|always|cancelled)\\s*\\(")) then $value
    else $value and $ctx.status.success end;
