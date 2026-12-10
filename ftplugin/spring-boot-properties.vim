vim9script
# application.properties of a Spring Boot project. The file type is the language id the Spring Boot language
# server expects (autoload/modules/java/springboot.vim); for everything else the buffer is a properties file.
if exists('b:did_ftplugin')
    finish
endif
runtime! ftplugin/jproperties.vim ftplugin/jproperties_*.vim ftplugin/jproperties/*.vim
# A key is one word, dots and dashes included: the completion offers what begins with the word before the
# cursor, and the server offers whole keys ("server.port" for "server.po").
setlocal iskeyword+=.,-