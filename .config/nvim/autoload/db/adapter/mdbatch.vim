" Location: autoload/db/adapter/mdbatch.vim
"
" vim-dadbod adapter wrapper for MySQL/MariaDB that drops the client's -t flag,
" so queries return the tab-separated rows the client uses for everything that
" is not interactive instead of its own +---+ grid. Selected through
" g:db_adapter_mysql / g:db_adapter_mariadb, see lua/dadbod_markdown.lua.

runtime autoload/db/adapter/mysql.vim
runtime autoload/db/adapter/mariadb.vim

let s:wrapped = {
      \ 'mysql': 'db#adapter#mysql#',
      \ 'mariadb': 'db#adapter#mariadb#',
      \ }

" mysql8:// and mariadb11:// are canonicalized by the plain adapters, so strip
" the version suffix before picking which one to forward to
function! s:delegate(url, fn, ...) abort
  let scheme = substitute(tolower(matchstr(a:url, '^[^:]\+')), '\d\+$', '', '')
  return call(get(s:wrapped, scheme, s:wrapped.mysql) . a:fn, [a:url] + a:000)
endfunction

function! db#adapter#mdbatch#canonicalize(url) abort
  return s:delegate(a:url, 'canonicalize')
endfunction

function! db#adapter#mdbatch#interactive(url) abort
  return s:delegate(a:url, 'interactive')
endfunction

function! db#adapter#mdbatch#filter(url) abort
  return filter(s:delegate(a:url, 'filter'), "v:val !=# '-t'") + ['-B']
endfunction

function! db#adapter#mdbatch#auth_pattern() abort
  return '^ERROR 104[45] '
endfunction

function! db#adapter#mdbatch#complete_opaque(url) abort
  return s:delegate(a:url, 'complete_opaque')
endfunction

function! db#adapter#mdbatch#complete_database(url) abort
  return s:delegate(a:url, 'complete_database')
endfunction

function! db#adapter#mdbatch#tables(url) abort
  return s:delegate(a:url, 'tables')
endfunction
