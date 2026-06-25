# cop-odds — Određivanje kladioničkih kvota kao problem optimizacije uz ograničenja

Funkcijska implementacija (Haskell) postupka određivanja
kladioničkih kvota, modeliranog kao problem optimizacije
(COP), s analizatorom koji nad stvarnim kvotama otkriva pogreške u konfiguraciji templatea.

---

## Sažetak

Kladionica iz *fair kvota* (kvota bez marže) računa kvote tako da
doda maržu i primijeni pravila snappinga (zaokruživanja). Pravila su brojna i specifična po
tržištu, pa moguće da nakon primjene dobijemo kvote koje su previše iznad odnosno ispod fair odds.
Ovaj program postupak određivanja kvota predstavlja kao
problem optimizacije uz ograničenja, implementira ga kao čistu i testabilnu
funkcijsku jezgru te ga nad stvarnim kvotama izvodi kroz analizator koji
ispisuje konkretne nalaze. Pokazujemo da naivni snapping na odds ladder
sustavno precjenjuje maržu te uvodimo optimizator koji tu pogrešku uklanja.

---

## 1. Uvod

Određivanje kvote jednog tržišta je jedan korak: uzmi *fair kvote*, dodaj
*maržu* (overround) te primijeni pravila snappinga, i dobiješ *kladioničarske
kvote*. Dva pitanja na koja je u praksi teško jednoznačno odgovoriti:

1. **Postiže li izlaz stvarno ciljanu maržu?**
2. **Gdje i zašto odstupa?**

Snapping na odds ladder, permissible pairs
i raspodjela marže (favorite–longshot) postoje
kako bi kladionica nudila konkurentne kvote (dovoljno privlačne igraču u
odnosu na konkurenciju) uz **što veći hold**, odnosno što veću zaradu kladionice. To su dva suprotstavljena cilja:
previsoka marža
otjera igrača, preniska smanji zaradu. Postupak određivanja kvota je stoga
balansiranje: pogoditi ciljani hold, a da kvote ostanu tržišno konkurentne.

Cilj projekta je odgovoriti na oba pitanja: postupak određivanja kvota napisati
kao izvršiv i provjerljiv model, izvesti ga nad stvarnim kvotama, i svako pravilo
učiniti vidljivim. Time se tiha pogreška u konfiguraciji može vidjeti nakon što se pokrene pipeline.


---

## 2. Teorijska podloga

**Kvota i implicirana vjerojatnost.** Decimalna kvota `o` ishoda odgovara
impliciranoj vjerojatnosti `p = 1/o`. Zbroj impliciranih vjerojatnosti svih
ishoda tržišta je `S = Σ pᵢ`. Za *fair* (pošteno) tržište bez marže vrijedi
`S ≈ 1`, odnosno *overround* `100·S ≈ 100 %`.

**Marža (overround).** Kladionica naplaćuje maržu tako da poveća zbroj
impliciranih vjerojatnosti iznad 100 %. Ciljani overround od npr. 110 % znači da
zbroj `Σ(1/o')` izlaznih kvota treba iznositi 1,10.


---

## 3. Model

Za jedno tržište:

| element           | u ovom modelu                              |
|-------------------|--------------------------------------------|
| varijable odluke  | izlazne kvote `o'ᵢ`                        |
| domena (CSP dio)  | rung ladder **ili** permissible pair       |
| tvrda ograničenja | `o'ᵢ ≥ 1,0`, na ladderu / permissible pair |
| cilj (COP dio)    | minimizirati `                             |postignuta marža − cilj|` |

CSP dio je diskretna domena: kladionica smije nuditi samo kvote koje dopušta
njezina ladder. Optimizacijski dio je pogoditi ciljani overround unutar te
domene. Upravo *snapping* neprekidne idealne kvote na diskretnu ladder
uzrokuje da `postignuto ≠ cilj`, a tu razliku mjerimo.

---

## 4. Metodologija: lanac pravila

```
1. [F] omogućeno      tržište uključeno/isključeno   
2. [F] filtar linija   linePatterns + maxLines       
3. [P] cjenovna grana  permissible pairs (7)  ILI  marža (3)
4. [P] snapping    optimizator ladder (6')
```

`[P]` = mijenja kvotu, `[F]` = filtrira tržišta. Implementiramo dva cjenovna
pravila (3, 4) — jedina koja pomiču kvote, dakle jedina u cilju COP-a. Market
ide točno jednom granom: parovi ili marža+ladder, nikad oboje. Ta je
isključivost iskazana sumarnim tipom (`PricingPath`), pa je kombinacija
"parovi pa ladder" nemoguća.


---

## 5. Formule

Svaka formula je jedna imenovana funkcija u `Cop.Odds`:

| #  | funkcija                | formula                                                   | uloga                                      |
|----|-------------------------|-----------------------------------------------------------|--------------------------------------------|
| 1  | `impliedProb`           | `pᵢ = 1/oᵢ`                                               | kvota → vjerojatnost                       |
| 2  | `bookSum` / `overround` | `S = Σpᵢ`, `100·S`                                        | mjera marže                                |
| 3  | `applyMargin`           | `o'ᵢ = oᵢ/(t/100)`                                        | ravnomjerna marža                          |
| 3  | `applyMarginAlpha`      | `qᵢ = c·pᵢ^α`                                             | marža s favorite–longshot pristranošću     |
| 4  | `achievedMargin`        | `100·Σ(1/o')/Σ(1/o)`                                      | vrijednost cilja                           |
| 5  | `marginDeviation`       | `\|postignuto − cilj\|`                                   | cilj                                       |
| 6  | `snapToLadder`          | `argmin_{r∈L}\|r − o'\|`                                  | snapping pojedinog ishoda                  |
| 6' | `snapBook`              | `argmin` po kombinacijama rungova od `\|Σ(1/o') − cilj\|` | optimizator ladder                         |
| 7  | `snapToPair`            | `argmin_{(h,a)∈P}\|Δh − Δa\|`                             | cijena tržišta s 2 ishoda                  |
| 9  | `attributeError`        | `100·(1/snap − 1/ideal)/S`                                | doprinos pogrešci po ishodu                |
| 11 | `overReference`         | `o' > ref·(1+tol)`                                        | upozorenje: iznad fair / iznad referencije |

---

## 6. Ključne odluke (zašto)

- **Bez skidanja marže.** Ulazne kvote već dolaze kao *fair*, pa maržu
  primjenjujemo izravno (`o'ᵢ = oᵢ/m`), a postignutu maržu mjerimo *relativno na
  fair ulaz* (`100·Σ(1/o')/Σ(1/o)`). To je ispravno i za tržišta s preklapajućim
  ishodima (npr. dvostruka prilika) koja ne zbrajaju fair book na 100 %.

- **Optimizator ladder umjesto naivnog snappinga.** Snapping svakog
  ishoda na najbliži rung minimizira udaljenost *po ishodu*, ne *maržu* .
  Štoviše, jer je `1/o` konveksna, i simetrično snapping sustavno
  precjenjuje maržu (izmjerena pristranost +1,18 p.b.). Zato `snapBook` radi
  uravnoteženo snapping koje minimizira `|Σ(1/o') − cilj|` — *stvarno*
  rješavanje COP-a; testom dokazano da nikad nije lošije od najbližeg
  snappinga. Tako držimo ciljani hold bez nepotrebnog skraćivanja kvota.

- Pristranost favorite–longshot. Kladionice favoritu uzmu manje marze, a longshotu razmjerno više.
  Svaku impliciranu vjerojatnost težimo s pᵢ^α, pa je markup po ishodu qᵢ/pᵢ ∝ pᵢ^(α−1); kako je α−1 < 0, manji pᵢ (
  longshot) dobije veći markup. Koliko favoriziramo favorita određuje α — niži α = jača pristranost:

- α = 1 → bez pristranosti, svaki ishod isti markup (ravna marža);
- α = 0,9 (naš default) → blago: favorita uz p≈0,68 podignemo ~+5 %, longshota uz p≈0,13 ~+23 % (omjer ~4,5×);
- α → 0 → ekstremno, gotovo sva marža pada na longshote.

  Ključno: α mijenja samo raspodjelu marže po ishodima — ukupni overround (hold) renormalizacijom ostaje točno na cilju,
  neovisno o α.

- **Dopušteni parovi za tržišta s 2 ishoda.** Umjesto skaliranja marže biramo par
  iz unaprijed zadane permissible-pairs tablice; takva tržišta nose maržu ugrađenu u tablicu, pa
  za njih ciljani postotak nije izravno mjerodavan. To radimo kako bi smo uvijek osigurali konzistentne kvote.


- **Konkurentnost i hold.** Cilj je maksimizirati hold (overround) uz kvote koje
  ostaju konkurentne; `overReference` upozorava kad ponudimo kvotu veću od fair.

---

## 7. Implementacija i funkcijske paradigme

Jezgra je **čista funkcijska**: cijelo određivanje kvote je `solve :: Cop ->
Solution`, bez U/I i bez statea. Korištene paradigme:

- **Algebarski tipovi podataka.** `data PricingPath = ViaPairs … | ViaLadder … |
  ViaMargin` — isključivost grana je u tipu, ne u provjeri u izvođenju
  (*ilegalna stanja su nereprezentabilna*).
- **Podudaranje uzoraka** s provjerom iscrpnosti.
- **Funkcije višeg reda i kompozicija** (`map`, `zipWith`, `minimumBy`,
  `sortOn`;  `applyPath (selectPath c) c`).
- **`Maybe` monada** za opcionalnost (id ladder/parova), bez `null`.
- **Typeclass-evi** (`FromJSON` za ulaz, `Arbitrary` za testove).
- **Testiranje** (QuickCheck): zakoni nad stotinama nasumičnih ulaza.

**Arhitektura: adapter naspram jezgre.** Jezgra ne zna ništa o izvoru podataka;
čita samo sanitizirani generički JSON kvota. Prikupljanje i čišćenje (uklanjanje
identifikatora) je u zasebnim skriptama. *Zašto:* matematiku je tako moguće
izolirano testirati.

```
izvor ──collect-odds.sh──▶ sanitize.py ──▶ data/odds.json ─┐
                                                            ├─▶ jezgra ─▶ nalazi
                                       data/rules.txt ──────┘
```

---

## 8. Rezultati (nad stvarnim kvotama)

1. **Tržište točnog rezultata tiho krivo procijenjeno.** Ladder je
   ograničen na 50,0 dok kvote dosežu 141; optimizator ipak pogodi maržu 110 %,
   ali samo iskrivljujući pojedine cijene ~65 % (priklješteni longshoti +
   kompenzacija na sredini). Analizator imenuje uzrok (potrebna veći ladder).
2. **Sustavna pogreška +1,18 postotnih bodova** kod naivnog snappinga
   (konveksnost `1/o`), optimizator je uklanja (na +0,02 p.b.).
3. **Tržišta s kvotom iznad konkurentske** — zastavice konkurentnosti.

---

## 9. Korištenje

```sh
make test       # paket testova svojstvima
make collect    # osvježi data/odds.json iz živog izvora (bez prijave)
make audit      # razvrstani nalazi (data/rules.txt)
make audit-all  # isti uzorak protiv SVIH templatea (data/rules-*.txt)
make analyze    # potpuna trasa pravila po tržištu
make rules      # koje se pravilo aktivira po tržištu
make error      # doprinos pogrešci marže po ishodu
make demo-json  # kvote ulaz/izlaz + sažetak 
```

**Ciljevi marže (overround) i više templatea.** Ciljevi se preuzimaju iz
stvarnih templatea (`scripts/templates-to-rules.py`) i imaju **overround od 110 %** —
kladionica nikad ne cilja poštenu kvotu od 100 %. Svaki template daje svoj
`data/rules-<ime>.txt` (npr. `rules-inplay-standard.txt`, `rules-test-new.txt`
s ciljevima 110/125/130), pa `make audit-all` testira sve odjednom. Tržišta s 2
ishoda nose maržu iz pairs tablice (~108 %); ako je ispod cilja od 110 %,
auditor to javi (npr. *"margin 106.0 vs target 110.0 (-4.0pp)"*).

**`make audit` — što popraviti:**

```
== template audit ==
  [ERROR] CORRECT_SCORE     odds reach 141 > ladder cap 50: tail outcomes clamp,
                            65% odds distortion to hold margin +0.0pp. Use fbmax300/500.
  [WARN ] TOTAL_GOALS_FT    offers above bet365: outcome 1 at 1.85 > bet365 1.82 — -EV.
  [INFO ] DRAW_NO_BET_FT    not present in the live book (disabled or not offered).
```

**`make analyze` — kako je svako pravilo primijenjeno po tržištu:**

```
═══ MATCH: data/odds.json  (18 markets, FLB alpha=0.90) ═══
    avg overround 109.8%   margin bias +0.02pp   avg drift 19%   maxDrift>25%: 3   issues: 0

▸ MATCH_WINNER_FT       [margin+ladder]  target 110%  OK
    fair odds in                 overround 100.0%
    rule 3  margin (FLB a=0.90)  overround 110.0%
    rule 4  ladder snap (fbmax50) overround 110.0%
    outcomes (fair -> priced, vig):
      1.47     -> 1.40       +5.0% vig      ← favorite: manje marže
      7.72     -> 6.30      +22.6% vig      ← longshot: više marže (FLB)
    achieved 110.0%  (target 110, +0.03pp)   max drift 18%
```

Svaki blok trasira cijeli lanac: fair ulaz → svako pravilo i overround koji
proizvodi → kvote i vig po ishodu → presuda → zastavice iznad reference.

---

## 10. Testiranje

Dvije razine, oba kroz `make test`.

**(a) Property testovi** (`test/Spec.hs`, QuickCheck) — matematički zakoni nad
nasumičnim ulazima:

- marža nad fair kvotama točno pogađa cilj (bez ladder)
- ravnomjeran pomak kod ravne marže; FLB longshotima naplaćuje više
- α=1 svodi se na ravnu maržu
- optimizator ladder **nikad nije lošiji** od snappinga na najbliži rung
- svaka snappana kvota je stvaran rung; unutar 3 % na likvidnoj knjizi
- izlaz permissible pairs je permissible pair
- doprinosi pogrešci po ishodu zbrajaju se u ukupnu pogrešku marže
- `overReference` označava kvote iznad reference, poštujući toleranciju

**(b) User-story (policy) testovi** (`test/Policy.hs`) — poslovne invarijante
provjerene kroz COP nad stvarnim templateima (`data/rules-*.txt`) i uzorkom
(`data/odds.json`). Svaka priča ruši build ako padne:

- *Kao kladionica, nijedno tržište ne cilja maržu < 110 %* → svaki target ≥ 110.
- *Kao kladionica, pogađam ciljani hold na margin tržištima* → `|postignuto − cilj| ≤ 1 pp`.
- *Kao kladionica, želim biti upozoren kad ljestvica ne drži raspon* → correct-score
  na fbmax50 pokazuje distorziju > 25 %.
- *Kao kladionica, svaka ponuđena kvota je stvarna* → sve izlazne kvote ≥ 1,0.

---

## 11. Razvoj i naučeno

Model se kroz iteracije bitno mijenjao; ključni pomak bio je od naivnog snappinga
(svaki ishod na najbliži rung) prema `snapBook` optimizatoru. Tek kad je
analizator počeo ispisivati maržu po tržištu, *izmjerili* smo sustavnu
pristranost od **+1,18 p.b.**, objasnili je konveksnošću `1/o` i uklonili
optimizatorom (na +0,02 p.b.).

Glavne lekcije:

- **COP/CSP vrijedi samo ako solver doista rješava cilj** — naivno snapping
  "izgleda" kao rješenje, ali ne minimizira maržu.
- **Mjerenje prethodi ispravku** — pogrešku smo izmjerili nad podacima, ne
  pretpostavili.
- **Pogreška marže = jaz optimalnosti** (udaljenost heuristike od optimuma).
- **Tipovi nose pravila** — `PricingPath` čini "parovi i ladder zajedno"
  nemogućim već u prevođenju.

---

## 12. Zaključak

Pitanje "je li naš cjenik kvota ispravan?" pretvorili smo u jednu naredbu koja
stvarne kvote provede kroz stvarna pravila i ispiše pogreške. Usput smo granu
ladder učinili pravim optimizatorom i dodali maržu s pristranošću
favorite–longshot. Projekt pokazuje vrijednost formalnog (COP/CSP) i čistog
funkcijskog pristupa: pravila su eksplicitna, provjerljiva i trasirana.

---

## 13. Primjer ispisa: marža kroz pravila + dokaz ispravnosti

Stvarni ispis `make analyze` nad pohranjenim uzorkom (`data/odds.json`).

**(a) Tržište s margin+ladder granom.** Vidi se kako overround raste kroz
pravila — `fair 100 % → margin 110 % → ladder 110 %` — i da postignuto pogađa
cilj na 0,03 p.b. Vig po ishodu pokazuje favorite–longshot: longshot nosi
+22,6 %, favorite samo +5,1 %.

```
▸ MATCH_WINNER_FT        [margin+ladder]  target 110%  OK
    fair odds in                 overround 100.0%
    rule 3  margin (FLB a=0.90)  overround 110.0%
    rule 4  ladder snap (fbmax50) overround 110.0%
    outcomes (fair -> priced, vig):
      7.72     -> 6.30      +22.6% vig      ← longshot: više marže
      5.24     -> 4.40      +19.1% vig
      1.47     -> 1.40       +5.1% vig      ← favorite: manje marže
    achieved 110.0%  (target 110, +0.03pp)   max drift 18%
```

**(b) Tržište s 2 ishoda (pairs grana).** Overround dolazi iz permissible-pairs
tablice (`fair 100 % → pairs 108,1 %`), ne iz skaliranja marže.

```
▸ TOTAL_GOALS_FT         [pairs]  target 100%  OK
    fair odds in                 overround 100.0%
    rule 3  pairs snap (fbmax20) overround 108.1%
    outcomes (fair -> priced, vig):
      1.97     -> 1.85       +6.7% vig
      2.03     -> 1.85       +9.6% vig
    achieved 108.1%  (target 100, +8.11pp)   max drift 9%
```

**(c) Dokaz ispravnosti e.** Preko svih margin tržišta prosječna
apsolutna pogreška je **0,10 p.b.**, pristranost **+0,02 p.b.**, i **nijedno**
tržište nije infeasible. Drugim riječima: pricing pogađa ciljani hold (110 %)
gotovo točno, a optimizator je uklonio sustavnu pristranost (prije +1,18 p.b.).

```
    avg overround 109.8%   margin bias +0.02pp   avg drift 19%   issues: 0

== book margin error (margin-scaled markets) ==
  markets        : 9
  mean |error|   : 0.10 pp
  bias (signed)  : +0.02 pp  (overcharging)
  infeasible     : none
  pairs markets  : 9 (margin set by pairs table; achieved 108.1..110.4)
```

Uz to, paket testova svojstvima (`make test`, 14 testova) dokazuje invarijante
nad nasumičnim ulazima — npr. da `snapBook` nikad nije lošiji od naivnog
snappinga i da marža nad fair kvotama točno pogađa cilj.

---

## Struktura projekta

```
src/Cop/Odds.hs     COP: formule, lanac pravila, solve, ograničenja
src/Cop/Market.hs   imenovana tržišta, pravila, čitanje JSON uzorka
src/Cop/Seed.hs     stvarne ladder/parovi (generirano; scripts/extract-seed.py)
app/Main.hs         analizator / auditor (CLI)
test/Spec.hs        paket testova svojstvima
data/odds.json      sanitizirani uzorak živih kvota
data/rules.txt      cjenovna politika (cilj % + id parova po tržištu, ladder, α)
scripts/            adapter (collect-odds.sh, sanitize.py) + extract-seed.py
```

**Postavljanje.** Potreban [stack](https://www.haskellstack.org). Prvi
`make test` preuzima GHC i ovisnosti. `make audit` radi nad pohranjenim uzorkom
— bez mreže i prijave.
