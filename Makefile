# cop-odds — easy commands. Install stack: https://www.haskellstack.org
.PHONY: help test demo exact clean fetch

help:
	@echo "make test    # run the property suite (stack test)"
	@echo "make demo    # price the esoccer book (ladder on) -> odds in/out + deviation"
	@echo "make error   # same + per-outcome margin-error attribution"
	@echo "make rules   # show the resolved rule per market (which rule fires)"
	@echo "make analyze # per-match, per-market full rule trace (every rule applied)"
	@echo "make exact   # same, no ladder snapping (achieved == target)"
	@echo "make collect # collect a sanitized live odds fixture -> data/odds.json"
	@echo "make audit   # audit data/rules.txt against data/odds.json -> findings"
	@echo "make audit-all # audit every data/rules-*.txt template against the fixture"
	@echo "make clean    # remove build artifacts"

test:
	stack test

demo:
	stack run cop-odds-demo

error:
	stack run cop-odds-demo -- data/odds.json data/rules.txt --error

rules:
	stack run cop-odds-demo -- data/odds.json data/rules.txt --rules

analyze:
	stack run cop-odds-demo -- data/odds.json data/rules.txt --analyze

exact:
	stack run cop-odds-demo -- data/odds.json data/rules.txt --no-ladder

collect:
	./scripts/collect-odds.sh

audit:
	./scripts/audit.sh

audit-all:
	./scripts/audit-all.sh

demo-json:
	stack run cop-odds-demo -- data/odds.json data/rules.txt

clean:
	stack clean
