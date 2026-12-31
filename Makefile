.POSIX:
.PHONY: all check clean install

all:
	@bash -euo pipefail -c 'source ./configure; naoko_cfg_make_all'

check:
	@bash -euo pipefail -c 'source ./configure; naoko_cfg_make_check'

clean:
	@rm -f -- ./naoko ./config.status

install:
	@bash -euo pipefail -c 'source ./configure; naoko_cfg_make_install'
