vim9script
# application.yml of a Spring Boot project. The file type is the language id the Spring Boot language server
# expects (autoload/modules/java/springboot.vim); for everything else the buffer is YAML. The highlighting comes
# from syntax/ of this config in the same way.
if exists('b:did_ftplugin')
    finish
endif
runtime! ftplugin/yaml.vim ftplugin/yaml_*.vim ftplugin/yaml/*.vim
runtime! indent/yaml.vim
# A key can be typed as a path ("spring.application.name"): the server offers the keys that begin with it and
# writes the chosen one as nested keys. The path is one word for the completion, dots and dashes included.
setlocal iskeyword+=.,-