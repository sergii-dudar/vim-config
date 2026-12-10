vim9script
# JSON normalization: unwrap stringified JSON objects/arrays and format them (lua/utils/json/normalize.lua).
# Both a quoted string literal (`"{\"a\":1}"`) and its bare escaped body (`{\"a\":1}`, e.g. copied out of a
# Java string literal or a log line) are unwrapped.
#
# • Format — pretty-print JSON text with jq when available
# • Normalize — unwrap and format JSON text
# • NormalizeBuffer — unwrap and format the JSON of the current buffer
# • NormalizeSelection — unwrap and format the JSON of the last visual selection
#
# A text with nothing to unwrap or to format (no JSON, or JSON that is formatted already) is left as it is.

import autoload 'utils/notify.vim'

# json_decode() result plus whether the text was valid JSON at all (the value itself can be v:null).
def Decode(content: string): list<any>
    try
        return [true, json_decode(content)]
    catch
        return [false, null]
    endtry
enddef

def LooksLikeJsonContainer(content: string): bool
    const trimmed = trim(content)
    return (trimmed[0] == '{' && trimmed[-1] == '}') || (trimmed[0] == '[' && trimmed[-1] == ']')
enddef

# Follow a decoded JSON string down to the JSON object or array text it holds, '' when it holds none.
def UnwrapJsonString(decoded: string): string
    var candidate = trim(decoded)
    for _ in range(5)
        if !LooksLikeJsonContainer(candidate)
            return ''
        endif
        const [valid, nested] = Decode(candidate)
        if !valid
            return ''
        endif
        if type(nested) != v:t_string
            return candidate
        endif
        const next_candidate = trim(nested)
        if next_candidate == candidate
            return ''
        endif
        candidate = next_candidate
    endfor
    return ''
enddef

# Unescape stringified JSON that lost its surrounding quotes, e.g. `{\"name\":\"Ada\"}`. The text is decoded as
# the body of a JSON string literal first, so `\\`, `\n`, `\uXXXX` and nested `\\\"` resolve as well; a plain
# `\"` -> `"` replacement is the fallback for input that mixes escaped and plain quotes.
def UnescapeCandidates(content: string): list<string>
    if stridx(content, '\"') < 0
        return []
    endif
    var candidates: list<string> = []
    const [valid, decoded] = Decode('"' .. content .. '"')
    if valid && type(decoded) == v:t_string
        candidates->add(decoded)
    endif
    candidates->add(content->substitute('\\"', '"', 'g'))
    return candidates
enddef

def UnwrapStringifiedJson(content: string): string
    const [valid, decoded] = Decode(content)
    if valid && type(decoded) != v:t_string
        return content
    endif
    for candidate in valid ? [decoded] : UnescapeCandidates(content)
        const unwrapped = UnwrapJsonString(candidate)
        if !empty(unwrapped)
            return unwrapped
        endif
    endfor
    return content
enddef

export def Format(content: string): string
    if !executable('jq')
        return content
    endif
    const result = system('jq .', content)
    return v:shell_error == 0 && !empty(result) ? result : content
enddef

export def Normalize(content: string): string
    return Format(UnwrapStringifiedJson(trim(content)))
enddef

# The lines of the normalized {text}; none when there is nothing to unwrap or to format in it: then the text
# is not touched, and a message says so. Empty lines at the beginning and at the end are left out (jq ends its
# output with a line break); the ones in between belong to the text.
def Lines(text: string): list<string>
    const normalized = trim(Normalize(text), "\n")
    if empty(normalized) || trim(normalized) ==# trim(text)
        notify.Info('Nothing to normalize: no JSON here, or it is formatted already')
        return []
    endif
    return normalized->split("\n", true)
enddef

export def NormalizeBuffer()
    const lines = Lines(getline(1, '$')->join("\n"))
    if empty(lines)
        return
    endif
    if line('$') > len(lines)
        deletebufline('', len(lines) + 1, '$')
    endif
    setline(1, lines)
enddef

# Replaces the last visual selection ('< .. '>). The new text goes through a register so that it is one undo
# step and a charwise selection inside a line keeps what is around it.
export def NormalizeSelection()
    const kind = visualmode() == 'V' ? 'V' : 'v'
    const selected = getregion(getpos("'<"), getpos("'>"), {type: kind})
    const lines = Lines(selected->join("\n"))
    if empty(lines)
        return
    endif
    const saved = getreginfo('z')
    setreg('z', lines, kind)
    # P, not p: the replaced text must not land in the unnamed register (and with it in the clipboard)
    silent normal! gv"zP
    setreg('z', saved)
enddef