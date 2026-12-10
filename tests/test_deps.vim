vim9script
# autoload/modules/java/deps.vim without a language server: where the sources of a jar are (Maven and Gradle
# caches), which dependencies are searched by default, unpacking, and what the two picker scripts print.

import autoload 'modules/java/deps.vim'

const repository = $TEST_TMP .. '/.m2/repository'
const gradle = $TEST_TMP .. '/gradle/caches/modules-2/files-2.1'

# A jar and, with {source_file}, its sources jar with that file in it.
def MakeJar(dir: string, name: string, source_file: string = '', text: list<string> = [])
    mkdir(dir, 'p')
    writefile([], $'{dir}/{name}.jar')
    if empty(source_file)
        return
    endif
    const staging = $TEST_TMP .. '/staging-' .. name
    mkdir(staging .. '/' .. fnamemodify(source_file, ':h'), 'p')
    mkdir(staging .. '/META-INF', 'p')
    writefile(text, staging .. '/' .. source_file)
    writefile(['Manifest-Version: 1.0'], staging .. '/META-INF/MANIFEST.MF')
    system($'cd {shellescape(staging)} && zip -q -r {shellescape(dir .. "/" .. name .. "-sources.jar")} .')
enddef

def TestPaths()
    const assertj = repository .. '/org/assertj/assertj-core/3.25.1/assertj-core-3.25.1.jar'
    g:Equal('maven: the sources jar and its directory are beside the jar',
        [repository .. '/org/assertj/assertj-core/3.25.1/assertj-core-3.25.1-sources.jar', repository .. '/org/assertj/assertj-core/3.25.1/assertj-core-3.25.1-sources'],
        deps.ResolveSources(assertj))
    g:Equal('maven: label', 'org.assertj:assertj-core:3.25.1', deps.ModuleLabel(repository .. '/org/assertj/assertj-core/3.25.1/assertj-core-3.25.1-sources'))

    const gradle_jar = gradle .. '/org.mapstruct/mapstruct/1.5.5.Final/aaa111/mapstruct-1.5.5.Final.jar'
    g:Equal('gradle: no sources in the cache', [], deps.ResolveSources(gradle_jar))
    mkdir(gradle .. '/org.mapstruct/mapstruct/1.5.5.Final/bbb222', 'p')
    writefile([], gradle .. '/org.mapstruct/mapstruct/1.5.5.Final/bbb222/mapstruct-1.5.5.Final-sources.jar')
    g:Equal('gradle: the sources jar is in another hash directory of the version',
        [gradle .. '/org.mapstruct/mapstruct/1.5.5.Final/bbb222/mapstruct-1.5.5.Final-sources.jar', gradle .. '/org.mapstruct/mapstruct/1.5.5.Final/bbb222/mapstruct-1.5.5.Final-sources'],
        deps.ResolveSources(gradle_jar))
    g:Equal('gradle: label', 'org.mapstruct:mapstruct:1.5.5.Final',
        deps.ModuleLabel(gradle .. '/org.mapstruct/mapstruct/1.5.5.Final/bbb222/mapstruct-1.5.5.Final-sources'))
    g:Equal('gradle: the group as a path, for the filters', 'org/mapstruct/mapstruct/1.5.5.Final/aaa111/mapstruct-1.5.5.Final.jar', deps.CoordinatePath(gradle_jar))
    g:Equal('a path outside the caches has no label', '', deps.ModuleLabel('/tmp/x-sources'))

    # the filtered set: a list of what is included, else everything but a list
    g:java_deps_include = ['org.assertj:assertj-core', 'org.mapstruct']
    g:Check('included by group and artifact', !deps.IsIgnored(assertj))
    g:Check('included by group, in a gradle cache', !deps.IsIgnored(gradle_jar))
    g:Check('another artifact of the group is not', deps.IsIgnored(repository .. '/org/assertj/assertj-guava/3.25.1/assertj-guava-3.25.1.jar'))
    g:java_deps_include = []
    g:java_deps_ignore = ['com.google']
    g:Check('no include list: everything', !deps.IsIgnored(assertj))
    g:Check('but what is ignored', deps.IsIgnored(repository .. '/com/google/guava/guava/33.0/guava-33.0.jar'))
    g:java_deps_include = ['org.assertj:assertj-core']
enddef

def TestLoad()
    MakeJar(repository .. '/org/assertj/assertj-core/3.25.1', 'assertj-core-3.25.1', 'org/assertj/core/api/Assertions.java',
        ['package org.assertj.core.api;', '', 'public class Assertions {', '    public static void assertThat() {}', '}'])
    MakeJar(repository .. '/com/google/guava/guava/33.0', 'guava-33.0', 'com/google/common/collect/Lists.java',
        ['package com.google.common.collect;', 'public class Lists {', '    // assertThat is named here too', '}'])
    MakeJar(repository .. '/org/nosources/lib/1.0', 'lib-1.0')
    # unpacked already, by this or by the other editor
    MakeJar(repository .. '/org/done/done/2.0', 'done-2.0')
    mkdir(repository .. '/org/done/done/2.0/done-2.0-sources/org/done', 'p')
    writefile(['package org.done;'], repository .. '/org/done/done/2.0/done-2.0-sources/org/done/Done.java')

    const jars = ['assertj/assertj-core/3.25.1/assertj-core-3.25.1', 'nosources/lib/1.0/lib-1.0', 'done/done/2.0/done-2.0']
        ->mapnew((_, path) => $'{repository}/org/{path}.jar') + [repository .. '/com/google/guava/guava/33.0/guava-33.0.jar',
        '/project/target/classes', repository .. '/org/assertj/assertj-core/3.25.1/assertj-core-3.25.1.jar']
    var state = {done: false}
    deps.LoadJars(jars, () => {
        state.done = true
    })
    g:Check('loading ends', g:WaitFor(() => state.done == true))
    const assertj_dir = repository .. '/org/assertj/assertj-core/3.25.1/assertj-core-3.25.1-sources'
    g:Equal('the filtered directories', [assertj_dir], deps.SourceDirs())
    g:Equal('all directories: every jar with sources, once', 3, len(deps.SourceDirs(true)))
    g:Check('a sources jar is unpacked', filereadable(assertj_dir .. '/org/assertj/core/api/Assertions.java'))
    g:Check('also one that is not in the filtered set', filereadable(repository .. '/com/google/guava/guava/33.0/guava-33.0-sources/com/google/common/collect/Lists.java'))
    g:Check('a jar without sources is counted', g:utils#notify#History()->join(' / ') =~# '1 dependencies have no sources jar')

    # what the pickers show: the scripts read the lists of directories that were written
    const lists = glob(g:vim_state_dir .. '/java-deps/*-filtered.txt', false, true)
    g:Equal('the list of the filtered directories is written', [assertj_dir], empty(lists) ? [] : readfile(lists[0]))
    const arguments = $'{shellescape(lists[0])} {shellescape(lists[0]->substitute("-filtered", "-all", ""))}'
    const files_script = g:vim_config_dir .. '/bin/java-deps-files'
    g:Equal('files: path in the sources, artifact, full path',
        [$"org/assertj/core/api/Assertions.java\tassertj-core-3.25.1\t{assertj_dir}/org/assertj/core/api/Assertions.java"],
        systemlist($'{shellescape(files_script)} {arguments}'))
    const all_files = systemlist($'FZF_PROMPT="Deps [all]> " {shellescape(files_script)} {arguments}')
    g:Equal('files of all dependencies, without manifests', ['com/google/common/collect/Lists.java', 'org/assertj/core/api/Assertions.java', 'org/done/Done.java'],
        all_files->mapnew((_, line) => split(line, "\t")[0])->sort())

    const grep_script = g:vim_config_dir .. '/bin/java-deps-grep'
    g:Equal('grep: full path, line, artifact/path:line:column:text',
        [$"{assertj_dir}/org/assertj/core/api/Assertions.java\t4\tassertj-core-3.25.1/org/assertj/core/api/Assertions.java:4:24:    public static void assertThat() {{}}"],
        systemlist($'{shellescape(grep_script)} {arguments} assertThat'))
    g:Equal('grep in all dependencies', 2, len(systemlist($'FZF_PROMPT="Deps [all]> " {shellescape(grep_script)} {arguments} assertThat')))
    g:Equal('grep: nothing for an empty query', [], systemlist($'{shellescape(grep_script)} {arguments} ""'))
    g:Equal('grep: what is typed is text, not a command', [], systemlist($'{shellescape(grep_script)} {arguments} ' .. shellescape('$(touch ' .. $TEST_TMP .. '/injected)')))
    g:Check('nothing was run', !filereadable($TEST_TMP .. '/injected'))
enddef

def Test()
    TestPaths()
    TestLoad()
    # without jdtls there is no class path to ask for
    deps.Reset()
    var called = {yes: false}
    deps.Load(() => {
        called.yes = true
    })
    g:Check('no jdtls: nothing is loaded, and it says why', !called.yes && g:utils#notify#History()->join("\n") =~# 'jdtls is not running')
enddef

g:RunTest(Test)