vim9script
# autoload/modules/java/staticimport.vim: the ripgrep pattern for a word, what a matched line declares, the class
# of a line, the preferred dependencies, and a whole search with the import it adds. No language server.

import autoload 'modules/java/staticimport.vim'
import autoload 'modules/java/deps.vim'

def TestPatterns()
    g:Equal('a method: static and the name on one line', 'static[\s]+.*[\s]+assertThat\(', staticimport.SearchPattern('assertThat'))
    g:Equal('a method by its beginning', 'static[\s]+.*[\s]+assert[a-zA-Z0-9_]*\(', staticimport.SearchPattern('assert', true))
    g:Check('a constant: a field or an enum constant', staticimport.SearchPattern('MAX_SIZE') =~# 'MAX_SIZE\[\\s\]\*\[,=;\]|(?:^|,)')
    g:Equal('no word, no pattern', '', staticimport.SearchPattern(''))

    g:Equal('method', 'assertThat', staticimport.MemberOf('    public static <T> ObjectAssert<T> assertThat(T actual) {', 'assertThat'))
    g:Equal('the word wins over a longer name on the line', 'of', staticimport.MemberOf('    static <E> List<E> of(E e1) { return ofNullable(e1); }', 'of'))
    g:Equal('a name the word begins', 'assertThat', staticimport.MemberOf('    public static AbstractAssert assertThat(Object o) {', 'assertTh'))
    g:Equal('constant with a value', 'MAX_SIZE', staticimport.MemberOf('    public static final int MAX_SIZE = 10;', 'MAX_SIZE'))
    g:Equal('one of several enum constants on a line', 'DEBTOR', staticimport.MemberOf('    NONE, DEBTOR, CREDITOR;', 'DEBTOR'))
    g:Equal('the last enum constant, nothing behind it', 'CREDITOR', staticimport.MemberOf('    CREDITOR', 'CREDITOR'))
    g:Equal('enum constant with arguments', 'ACTIVE', staticimport.MemberOf('    ACTIVE("a"),', 'ACTIVE'))
    g:Equal('without a word: a field', 'DEFAULT_ZONE', staticimport.MemberOf('    ZoneId DEFAULT_ZONE = ZoneId.of("UTC");'))
    g:Equal('without a word: a method, not a keyword', '', staticimport.MemberOf('        if (x) {'))

    const source = [
        'package org.acme.util;',                    # 1
        '',
        'public final class Outer {',
        '',
        '    public static final int LIMIT = 5;',    # 5
        '',
        '    public enum Kind {',
        '        SMALL,',                            # 8
        '        LARGE;',
        '',
        '        static class Deep {',               # 11
        '            static int depth() { return 3; }',
        '        }',
        '    }',
        '',
        '    public static String join(String a) {', # 16
        '        return a;',
        '    }',
        '}',
    ]
    g:Equal('a member of the top-level class', 'org.acme.util.Outer', staticimport.ClassAt(source, 5, 'Outer.java'))
    g:Equal('a constant of a nested enum', 'org.acme.util.Outer.Kind', staticimport.ClassAt(source, 8, 'Outer.java'))
    g:Equal('two levels down', 'org.acme.util.Outer.Kind.Deep', staticimport.ClassAt(source, 12, 'Outer.java'))
    g:Equal('after a nested type, back in the outer one', 'org.acme.util.Outer', staticimport.ClassAt(source, 16, 'Outer.java'))
    g:Equal('no type seen: the file name', 'Loose', staticimport.ClassAt(['int x;'], 1, '/a/Loose.java'))

    # how a candidate is shown: its classes first, then the package ('ignorecase' is set in this config)
    g:Check('ignorecase is set', &ignorecase)
    g:Equal('a member of a class', 'Assertions.assertThat  (org.assertj.core.api)',
        staticimport.Label({class: 'org.assertj.core.api.Assertions', member: 'assertThat'}))
    g:Equal('of a nested class: the outer class is no part of the package', 'Outer.Kind.FIRST  (org.acme.util)',
        staticimport.Label({class: 'org.acme.util.Outer.Kind', member: 'FIRST'}))
    g:Equal('a class without a package', 'Loose.x', staticimport.Label({class: 'Loose', member: 'x'}))
enddef

def TestPreferred()
    const repository = $TEST_TMP .. '/.m2/repository'
    const dirs = ['org/apache/commons/commons-lang3/3.14/commons-lang3-3.14-sources', 'org/apache/commons/commons-compress/1.26/commons-compress-1.26-sources',
        'org/assertj/assertj-core/3.25.1/assertj-core-3.25.1-sources', 'com/google/guava/guava/33.0/guava-33.0-sources']
        ->mapnew((_, path) => $'{repository}/{path}')
    mkdir(dirs[2] .. '/org/assertj/core/api', 'p')
    mkdir(dirs[2] .. '/org/assertj/core/internal', 'p')
    g:Equal('a group, with one artifact taken out again', [dirs[0]],
        staticimport.PreferredDirs(['org.apache.commons', '!org.apache.commons.commons-compress'], dirs))
    g:Equal('group and artifact with dots', [dirs[3]], staticimport.PreferredDirs(['com.google.guava.guava'], dirs))
    g:Equal('restricted to directories of its sources, the ones that exist', [dirs[2] .. '/org/assertj/core/api'],
        staticimport.PreferredDirs(['org.assertj:assertj-core#org/assertj/core/util;org/assertj/core/api'], dirs))
    g:Equal('nothing named, nothing found', [], staticimport.PreferredDirs(['org.nothing'], dirs))
enddef

def TestSearch()
    const module = getcwd() .. '/shop'
    mkdir(module .. '/src/main/java/org/acme/util', 'p')
    mkdir(module .. '/src/main/java/org/acme/order', 'p')
    mkdir(module .. '/src/test/java/org/acme', 'p')
    writefile([
        'package org.acme.util;',
        '',
        'public final class Texts {',
        '',
        '    public static final String EMPTY = "";',
        '    private static final String HIDDEN = "x";',
        '',
        '    public static String shorten(String text) {',
        '        return text;',
        '    }',
        '',
        '    private static String secret() { return HIDDEN; }',
        '',
        '    public enum Mode {',
        '        STRICT,',
        '        LENIENT',
        '    }',
        '}',
    ], module .. '/src/main/java/org/acme/util/Texts.java')
    writefile(['package org.acme;', '', 'public class Helpers {', '    public static String shorten(int n) { return ""; }', '}'],
        module .. '/src/test/java/org/acme/Helpers.java')
    const main_dirs = [module .. '/src/main/java']

    const found = staticimport.Candidates('shorten', main_dirs)
    g:Equal('a static method of the module', [['org.acme.util.Texts', 'shorten', 8]], found->mapnew((_, c) => [c.class, c.member, c.lnum]))
    g:Equal('a constant', ['org.acme.util.Texts.EMPTY'], staticimport.Candidates('EMPTY', main_dirs)->mapnew((_, c) => $'{c.class}.{c.member}'))
    g:Equal('an enum constant of a nested enum, the last one', ['org.acme.util.Texts.Mode.LENIENT'],
        staticimport.Candidates('LENIENT', main_dirs)->mapnew((_, c) => $'{c.class}.{c.member}'))
    g:Equal('private members are no candidates', [], staticimport.Candidates('secret', main_dirs) + staticimport.Candidates('HIDDEN', main_dirs))
    g:Equal('by its beginning', ['shorten'], staticimport.Candidates('short', main_dirs, true)->mapnew((_, c) => c.member))
    g:Equal('the whole word only, unless asked', [], staticimport.Candidates('short', main_dirs))

    # the quick way, in a file of the production code: one candidate, the import is added
    writefile(['package org.acme.order;', '', 'public class Order {', '    String name = shorten("x");', '}'], module .. '/src/main/java/org/acme/order/Order.java')
    execute 'edit' fnameescape(module .. '/src/main/java/org/acme/order/Order.java')
    cursor(4, 20)
    staticimport.QuickImport()
    g:Equal('the import is added, with its empty lines',
        ['package org.acme.order;', '', 'import static org.acme.util.Texts.shorten;', '', 'public class Order {'], getline(1, 5))
    g:Check('it says what it added', g:utils#notify#History()[-1] =~# 'Added: import static org.acme.util.Texts.shorten;')
    staticimport.QuickImport()
    g:Equal('not a second time', 7, line('$'))
    set nomodified
    enew!
enddef

def Test()
    TestPatterns()
    TestPreferred()
    TestSearch()
enddef

g:RunTest(Test)