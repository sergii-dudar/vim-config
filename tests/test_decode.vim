vim9script
# autoload/utils/decode.vim: the cases of lua/tests/utils/decode_util_spec.lua in the Neovim config.

import autoload 'utils/decode.vim'

const jwt_header = '{"alg":"HS256","typ":"JWT"}'
const jwt_payload = '{"sub":"1234567890","name":"John Doe","iat":1516239022}'
const jwt_header_b64 = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9'
const jwt_payload_b64 = 'eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ'
const jwt_signature = 'SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c'
const jwt = $'{jwt_header_b64}.{jwt_payload_b64}.{jwt_signature}'

def Hello(value: blob): string
    return blob2str(value)->join("\n")
enddef

def Test()
    # --- base64
    g:Equal('padded', 'hello', Hello(decode.DecodeBase64('aGVsbG8=')))
    g:Equal('unpadded', 'hello', Hello(decode.DecodeBase64('aGVsbG8')))
    g:Equal('line-wrapped', 'hello', Hello(decode.DecodeBase64("  aGVs\n  bG8=\n")))
    g:Equal('URL-safe alphabet', 0zFBFF, decode.DecodeBase64('-_8'))
    g:Equal('standard alphabet', 0zFBFF, decode.DecodeBase64('+/8='))
    for text in ['not base64!!', 'hello', 'a=b=', '', '====']
        g:Check($'not base64: "{text}"', decode.DecodeBase64(text) == null_blob)
    endfor

    # --- JWT
    var result = decode.DecodeJwt(jwt)
    g:Equal('jws kind', 'jwt', result.kind)
    g:Equal('jws header', {alg: 'HS256', typ: 'JWT'}, result.header)
    g:Equal('jws header text', jwt_header, result.header_text)
    g:Equal('jws payload', {sub: '1234567890', name: 'John Doe', iat: 1516239022}, result.payload)
    g:Equal('jws payload text', jwt_payload, result.payload_text)
    g:Equal('jws signature', jwt_signature, result.signature)

    result = decode.DecodeJwt($'{jwt_header_b64}.{jwt_payload_b64}.')
    g:Equal('unsigned token', ['jwt', ''], [result.kind, result.signature])

    result = decode.DecodeJwt($'{jwt_header_b64}.aGVsbG8.sig')
    g:Equal('payload that is not JSON stays text', [v:t_none, 'hello'], [type(result.payload), result.payload_text])

    result = decode.DecodeJwt($'{jwt_header_b64}..aXY.Y2lwaGVy.dGFn')
    g:Equal('jwe', ['jwe', {alg: 'HS256', typ: 'JWT'}], [result.kind, result.header])
    g:Check('jwe has no payload', !result->has_key('payload_text'))

    for text in ['aGVsbG8.aGVsbG8.sig', jwt_header_b64, $'{jwt_header_b64}.{jwt_payload_b64}', 'a.b.c.d']
        g:Equal($'not a jwt: {text[: 20]}', {}, decode.DecodeJwt(text))
    endfor

    # --- classification
    g:Equal('quotes and Bearer are stripped', 'jwt', decode.Decode($'  "Bearer {jwt}"  ').kind)
    g:Equal('Bearer prefix', 'jwt', decode.Decode('Bearer ' .. jwt).kind)
    g:Equal('single quotes', 'jwt', decode.Decode($"'{jwt}'").kind)
    result = decode.Decode(" aGVs\n   bG8=  ")
    g:Equal('base64 fallback', ['base64', 'hello'], [result.kind, Hello(result.decoded)])
    for text in ['', '""', 'plain words here', 'aGVs bG8=']
        g:Equal($'neither: "{text}"', {}, decode.Decode(text))
    endfor

    # --- time claims
    var now = 1516239022
    g:Equal('time claims', [
        '// iat: 2018-01-17T00:29:21Z (1d 1h ago)',
        '// nbf: 2018-01-18T01:30:22Z (now)',
        '// exp: 2018-01-18T02:31:23Z (expires in 1h 1m)',
    ], decode.TimeClaimLines({iat: now - 90061, nbf: now, exp: now + 3661}, now))
    g:Equal('expired, millisecond stamp', ['// exp: 2018-01-18T01:30:22Z (EXPIRED 2d ago)'],
        decode.TimeClaimLines({exp: 1516239022000, name: 'x'}, now + 172805))
    g:Equal('non-numeric claim', [], decode.TimeClaimLines({exp: 'soon'}, 0))
    g:Equal('leap day', ['// iat: 2024-02-29T12:00:00Z (now)'], decode.TimeClaimLines({iat: 1709208000}, 1709208000))

    # --- render
    var [lines, filetype] = decode.Render(decode.Decode(jwt), 1516239022 + 60)
    g:Equal('jwt file type', 'json5', filetype)
    g:Equal('jwt first line', '// header', lines[0])
    g:Check('jwt payload section', lines->index('// payload') > 0)
    g:Check('jwt time claim', lines->index('// iat: 2018-01-18T01:30:22Z (1m ago)') > 0)
    g:Equal('jwt signature lines', ['// signature (43 chars)', jwt_signature], lines[-2 :])
    # jq formats the JSON when it is installed
    g:Equal('jwt header json', {alg: 'HS256', typ: 'JWT'},
        json_decode(lines[1 : lines->index('// payload') - 1]->join('')))

    [lines, filetype] = decode.Render(decode.Decode($'{jwt_header_b64}.{jwt_payload_b64}.'), 0)
    g:Equal('unsigned marker', ['// signature (0 chars)', '// (none, unsigned token)'], lines[-2 :])

    [lines, filetype] = decode.Render(decode.Decode($'{jwt_header_b64}..aXY.Y2lwaGVy.dGFn'))
    g:Equal('jwe note', '// JWE: the payload is encrypted, only the header can be decoded', lines[-1])

    [lines, filetype] = decode.Render(decode.Decode('eyJhIjoxfQ=='))
    g:Equal('base64 json', ['json', {a: 1}], [filetype, json_decode(lines->join(''))])

    [lines, filetype] = decode.Render({kind: 'base64', decoded: str2blob(['one', 'two'])})
    g:Equal('base64 text', ['text', ['one', 'two']], [filetype, lines])

    [lines, filetype] = decode.Render({kind: 'base64', decoded: 0zFBFF006869})
    g:Equal('binary as xxd', ['xxd', ['00000000: fbff 0068 69' .. repeat(' ', 27) .. '  ...hi']], [filetype, lines])

    [lines, filetype] = decode.Render({kind: 'base64', decoded: 0zFBFF})
    g:Equal('invalid UTF-8 is binary', ['xxd', ['00000000: fbff' .. repeat(' ', 35) .. '  ..']], [filetype, lines])

    [lines, filetype] = decode.Render({kind: 'base64', decoded: 0z68C3A96C6C6F})
    g:Equal('valid UTF-8 is text', ['text', ['héllo']], [filetype, lines])

    # --- the selection ends up in a scratch split
    enew!
    setline(1, [$'token: {jwt}'])
    execute "normal! 0Wvg_\<Esc>"
    decode.DecodeSelection()
    g:Equal('scratch split is open', 2, winnr('$'))
    g:Equal('scratch split content', '// header', getline(1))
    g:Equal('scratch split syntax', 'json5', &syntax)
    execute "normal q"
    g:Equal('q closes the split', 1, winnr('$'))
enddef

g:RunTest(Test)