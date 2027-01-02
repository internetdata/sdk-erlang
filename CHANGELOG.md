# Changelog

What each release changed for you, newest first. Each line is a commit's summary, linked to its full description and diff. Releases before 1.6.1 are described by their release commits.

## 2.12.0 - 2027-01-02

### Features

- Check a download against its SHA-256 before it replaces your file ([`4bc2610`](https://github.com/internetdata/sdk-erlang/commit/4bc26107a3ab9aafe6373a0ca8b311960f8fc7d7))
- Warn once when the API key you pass is empty or unset ([`ac39449`](https://github.com/internetdata/sdk-erlang/commit/ac3944943fb833611402f362957ebc8954020f5e))
- Read abuse.kind, from the published spec of 2027-01-01 ([`3f0c0cb`](https://github.com/internetdata/sdk-erlang/commit/3f0c0cb239f41fa252edb7fc6221892963d14402))

### Fixes

- Middleware: say so when block_condition is null and nothing is blocked ([`b337547`](https://github.com/internetdata/sdk-erlang/commit/b3375478a857347d26e6ff359259282c9ec8682b))
- Middleware: ignore an alternative that names nothing in a condition's list ([`dd909f6`](https://github.com/internetdata/sdk-erlang/commit/dd909f62470964843657d7276938fa3a62f059d5))
- Refuse a base URL written without //, which printed its password ([`a9ec105`](https://github.com/internetdata/sdk-erlang/commit/a9ec105ea7e9d7794f513f751a2ee7c966cc8181))
- Middleware: recognize more crawlers ([`84e0b1a`](https://github.com/internetdata/sdk-erlang/commit/84e0b1a3e5bd9c42d0b1726fb0bf56486a472fdb))

## 2.11.2 - 2026-12-30

### Fixes

- Middleware: say a misspelled bound operator is a spelling to correct ([`a48b9f0`](https://github.com/internetdata/sdk-erlang/commit/a48b9f02b37a2ed9774cca58e8c84e7c379f9235))
- Take the published spec of 2026-12-29: new words for a low ISP proxy confidence ([`26ea434`](https://github.com/internetdata/sdk-erlang/commit/26ea4347704b85d1212a233cb3dda25f79c6b9f6))
- Middleware: recognize more crawlers ([`0596d32`](https://github.com/internetdata/sdk-erlang/commit/0596d32ef91f342ee0c44a931f268e253624e2d1))
- Keep your own httpc profile's settings across a restart of inets ([`71d1b44`](https://github.com/internetdata/sdk-erlang/commit/71d1b44cf0fdcd46bdd97cac83c2379c2a64190a))
- Middleware: read a balancer's port off before trusting its PROXY header ([`7d8caa4`](https://github.com/internetdata/sdk-erlang/commit/7d8caa4d2df03e29794af636abd66988d8d93727))
- Refuse an address written with a signed octet ([`2a4a03e`](https://github.com/internetdata/sdk-erlang/commit/2a4a03e0dbae5281434ee29bdc54adf2c336ff74))
- Refuse a base URL with an @ past its host ([`4fd4556`](https://github.com/internetdata/sdk-erlang/commit/4fd45561e7ec3d99e72b0e69c3da87d92c630534))

## 2.11.1 - 2026-12-29

### Fixes

- Refuse a cut-off password with your own transport too ([`83e9bf6`](https://github.com/internetdata/sdk-erlang/commit/83e9bf62ef1bc72d192484cc72b5ba74eb81d6af))
- Refuse a base URL whose password ends its host early ([`a504622`](https://github.com/internetdata/sdk-erlang/commit/a504622822ee44d6d5f37762b54dd5c0dea46cd0))
- Sign in on the apex when the base URL holds a login ([`aa6c1b2`](https://github.com/internetdata/sdk-erlang/commit/aa6c1b2c3cccd1216e7d738ff1a821a6e5fc43bc))
- Keep the httpc profile as ours when clients are built at once ([`2b65775`](https://github.com/internetdata/sdk-erlang/commit/2b6577532378a6bcf64a3401ca6514d1e82b6ea3))
- Refuse a base URL port of six digits or more ([`cdec9a9`](https://github.com/internetdata/sdk-erlang/commit/cdec9a9548248d602a3a17b97ab449be94423e41))
- Middleware: read an address a proxy wrote with its port ([`d52696d`](https://github.com/internetdata/sdk-erlang/commit/d52696d189e7a38ebcab9367f18d9107c754cdbe))
- Middleware: recognize three more crawlers ([`eba511e`](https://github.com/internetdata/sdk-erlang/commit/eba511e1f5037137b9312953b19d3302db308ad8))

## 2.11.0 - 2026-12-28

### Features

- Say how a residential or mobile proxy matched ([`0a624b8`](https://github.com/internetdata/sdk-erlang/commit/0a624b838b407dd40d964e403b390b18ffa1754d))

### Fixes

- Keep your httpc profile's proxy across a second restart of inets ([`a6b91bc`](https://github.com/internetdata/sdk-erlang/commit/a6b91bc60a853da6e0ac376290e1a77d363cd778))
- Keep a base URL's host when its path holds an @ ([`54154d8`](https://github.com/internetdata/sdk-erlang/commit/54154d8d06a73aed657f7893cb3f1b91fe891aae))
- Refuse a download link that is no whole http(s) URL ([`7735400`](https://github.com/internetdata/sdk-erlang/commit/77354005d6bfbb9947a9697c2ca3226ea4fe547c))
- Send the API key, not a base URL's login, on every API request ([`4c9cb4f`](https://github.com/internetdata/sdk-erlang/commit/4c9cb4fbcafbaa3dd277bbb606617590edc49722))
- Keep over-long batch lines from failing the addresses sent with them ([`db0785b`](https://github.com/internetdata/sdk-erlang/commit/db0785bb08908f5980582374b25fa45267fbab44))
- Middleware: recognize five more crawlers ([`ed1ce4c`](https://github.com/internetdata/sdk-erlang/commit/ed1ce4c0a39d2cbb0d9d0361ff8ff798d06672c7))

## 2.10.1 - 2026-12-27

### Fixes

- Middleware: read four more crawlers' names ([`4d833c5`](https://github.com/internetdata/sdk-erlang/commit/4d833c5e463d3a6f9525320873fb47ea65f48e04))
- Leave a profile your application started alone after inets restarts ([`9cbfe20`](https://github.com/internetdata/sdk-erlang/commit/9cbfe20640c261309a9695383c8ad53658549846))
- Refuse a base URL or download link with a port past 65535 at once ([`3bed279`](https://github.com/internetdata/sdk-erlang/commit/3bed279e20d778477ef49c047f7a559b62c861a7))
- Middleware: log nothing for a 404 to a zoned address ([`84058e4`](https://github.com/internetdata/sdk-erlang/commit/84058e4acb54010805b237ec192ab6480d83dad1))

## 2.10.0 - 2026-12-26

### Features

- Read a place's region and coordinate precision ([`3603b51`](https://github.com/internetdata/sdk-erlang/commit/3603b516c297f65103849dbc0d736fa636f5a183))
- Middleware: log a 404 as a wrong base URL ([`3d428eb`](https://github.com/internetdata/sdk-erlang/commit/3d428eb33779546db4fcf49e012d94d10b24b144))

### Fixes

- Refuse text that is no IP address without repeating it ([`93bf766`](https://github.com/internetdata/sdk-erlang/commit/93bf766b8d2713fb5861bd9c8882af836fdaeb4d))
- Refuse a lookup answer holding null anywhere but a place's coordinates ([`6183288`](https://github.com/internetdata/sdk-erlang/commit/6183288658bb711fdad207bd7c5088d55f7b277c))
- Keep a base URL's user and password out of printed clients and sign-in links ([`3670386`](https://github.com/internetdata/sdk-erlang/commit/36703865cb76256050e80110a226bec688ad72be))
- Refuse base URL logins httpc cannot decode, as bad_option in the middleware ([`85bdf83`](https://github.com/internetdata/sdk-erlang/commit/85bdf8387ff89b5d3153228d2fc32be9fbeb7ab4))
- Refuse options that are no map without printing them ([`ef7ae9d`](https://github.com/internetdata/sdk-erlang/commit/ef7ae9dc079ae3ae5e1d7d13bbd27d5bf1220dfd))
- Keep a middleware core working across hot code upgrades ([`410fd85`](https://github.com/internetdata/sdk-erlang/commit/410fd85525e5fc371ac4b10acddea6b07db9988c))
- Middleware: recognize eight more crawlers ([`28a4510`](https://github.com/internetdata/sdk-erlang/commit/28a45106071d09ed62c209a7d4fa300ec1898170))

## 2.9.0 - 2026-12-25

### Features

- Middleware: say when a crawler's agent was withheld from the lookup ([`30ab069`](https://github.com/internetdata/sdk-erlang/commit/30ab069ddda6cbf7a5e00e22c30c73ec57c1c219))

### Fixes

- Keep the API key out of the error when inets is stopped ([`bae68a0`](https://github.com/internetdata/sdk-erlang/commit/bae68a098f8ebb46c2fe5c3cac098abd04e476e2))
- Look up again after inets restarts, and name a crash in httpc without its stack ([`d9f96c4`](https://github.com/internetdata/sdk-erlang/commit/d9f96c4ffd4678a7aa621b988a0b20ce2a623831))
- Middleware: recognize seven more crawlers ([`b8c923e`](https://github.com/internetdata/sdk-erlang/commit/b8c923e3ad39509955043c02a0c2bca818edbd2e))

## 2.8.0 - 2026-12-24

### Features

- Middleware: log a lookup that fails, and a key that was never set ([`cd33972`](https://github.com/internetdata/sdk-erlang/commit/cd339728a13c499c93fdaf8f7046f9d81901f153))
- Middleware: report a misspelled bound operator by its path ([`e8eb232`](https://github.com/internetdata/sdk-erlang/commit/e8eb232b751cd34b7ab3e3a6ad7b9b343dd8d3e6))

### Fixes

- Keep the API key out of logs and crash reports ([`68166fd`](https://github.com/internetdata/sdk-erlang/commit/68166fd58758a1c5d6cd49401a65178cf3e2a114))
- A client kept from 2.7.1 still sends its key after an upgrade ([`9e98f4f`](https://github.com/internetdata/sdk-erlang/commit/9e98f4fb4892a87d164bb2c01e14d6925af7a401))
- Refuse an api_key that is no text without printing it ([`9c92e17`](https://github.com/internetdata/sdk-erlang/commit/9c92e1772e7885683ac9b0d224409f2fe1cadac6))
- Middleware: allow_bots sends no more of an agent than the API reads ([`5f6414e`](https://github.com/internetdata/sdk-erlang/commit/5f6414e1e24b99bf8d8afb41d54bc69202809f93))
- Retry a download redirect that carries no link ([`2f4a949`](https://github.com/internetdata/sdk-erlang/commit/2f4a94902b3768345706ed6c46f7babfdf85b51a))
- Bogons: a bare number, two octets or a hexadecimal octet is no address ([`193bcb2`](https://github.com/internetdata/sdk-erlang/commit/193bcb25830c75f66f26346a7838059698db0ce8))
- Middleware: the spent quota's line speaks of a key or an address ([`f83c08b`](https://github.com/internetdata/sdk-erlang/commit/f83c08b79e657e089b3eff9699b4e77bdc17aff8))
- Middleware: allow_bots sends the User-Agent of 8 more named crawlers ([`78310ee`](https://github.com/internetdata/sdk-erlang/commit/78310ee1c796d651cc881563490ed494de57e766))

## 2.7.1 - 2026-12-23

### Fixes

- Middleware: allow_bots sends the User-Agent of 14 more named crawlers ([`7b5cfed`](https://github.com/internetdata/sdk-erlang/commit/7b5cfed91dd5ddd9e905f6330c8ad7390bfad9c5))
- Spec 2026.12.22.2: a spent quota, and is_tor as any Tor node ([`00ca7bf`](https://github.com/internetdata/sdk-erlang/commit/00ca7bfa0ae68d8fdcbd7a4d09dd5a50508ecb07))
- Bogons: judge a zoned IPv6 address without its zone ([`e44f2b6`](https://github.com/internetdata/sdk-erlang/commit/e44f2b6b741badc6418ba69e356aaf28bd43f201))
- Middleware: warn of a non-public client address once, whatever the address ([`6b0d4d0`](https://github.com/internetdata/sdk-erlang/commit/6b0d4d082e033f5b87863a8faa258780de244771))
- Middleware: name a non-public client address without its zone ([`70ad0ac`](https://github.com/internetdata/sdk-erlang/commit/70ad0acabcea39a5aa714bfd403ddb9067201f61))
- Middleware: allow_bots remembers public addresses alone, each under its own text ([`6040bc9`](https://github.com/internetdata/sdk-erlang/commit/6040bc96ef1bfe5e8443e0b732a6761257f14996))
- An httpc profile your application started is tuned too ([`d41f6a3`](https://github.com/internetdata/sdk-erlang/commit/d41f6a3bb37691163cbef9834fd0c9e12e5f9084))
- Middleware: an unset client with no api_key beside it warns ([`c561910`](https://github.com/internetdata/sdk-erlang/commit/c561910f359dcef4961aa0e40a3074b23482e3cf))
- Keep within the connection cap of an httpc profile your application started ([`8646f6a`](https://github.com/internetdata/sdk-erlang/commit/8646f6ad15b7f4623ab9c469450b7d33df89c797))

## 2.7.0 - 2026-12-22

### Features

- Lookup: every spelling of an IPv6 address is one address ([`a8cc55b`](https://github.com/internetdata/sdk-erlang/commit/a8cc55b4a5e52063140d9a95d01810e712c1e099))

### Fixes

- A request never waits for another caller's answer ([`f477e04`](https://github.com/internetdata/sdk-erlang/commit/f477e04f4981d951c4f20694ea557d6eaf371d2e))
- Batch: bytes that are not UTF-8 fail no other address ([`ff00128`](https://github.com/internetdata/sdk-erlang/commit/ff00128f9ac55e784d61b2eca67ca82701ed2f61))
- Middleware: refuse or warn at build of an option no request could use ([`553f967`](https://github.com/internetdata/sdk-erlang/commit/553f9672e1e51dbccd1abe57d47d0a6951bf4ee2))
- Middleware: a header that is not UTF-8 no longer fails the request ([`2c1b5a9`](https://github.com/internetdata/sdk-erlang/commit/2c1b5a9b6047e307668630325e42077e7731c7da))
- Middleware: a null api_key warns that no key is set ([`87046e0`](https://github.com/internetdata/sdk-erlang/commit/87046e02306be2729098a673db98eee7a136a073))
- An answer whose AS lacks its country or RPKI status is refused ([`05074c2`](https://github.com/internetdata/sdk-erlang/commit/05074c266e985804ce72b04e692422ff5994da23))
- Device poll: a fractional expires_in waits whole milliseconds ([`76cdfb2`](https://github.com/internetdata/sdk-erlang/commit/76cdfb27d55e8e064550b47e28d2ff6d2da7ce0a))
- Middleware: allow_bots sends the User-Agent of Klaviyo's crawler ([`f29b970`](https://github.com/internetdata/sdk-erlang/commit/f29b970e14bf31bf8c3da8bf7988f0b0c174b8e9))
- Spec 2026.12.22: the 429 for a day's keyless lookups, and how sure a confidence is ([`fcd2b54`](https://github.com/internetdata/sdk-erlang/commit/fcd2b54e0d6f5ccacc665a624fe2d6171a0b9240))

## 2.6.1 - 2026-12-21

### Fixes

- Middleware: refuse a bound whose limit is no number ([`aec9545`](https://github.com/internetdata/sdk-erlang/commit/aec9545f9189128ddf4416c4c8b1dc7ef083a4c3))
- Middleware: allow_bots sends the User-Agent of 6 more named crawlers ([`e856704`](https://github.com/internetdata/sdk-erlang/commit/e856704601fa42230b76524cab74ccb13568cf73))
- Middleware: allow_bots sends the User-Agent of 6 more named crawlers ([`a7ad453`](https://github.com/internetdata/sdk-erlang/commit/a7ad4533d10c9dbee53717c15eb62c2505cf2d3f))
- Re-pin the spec to 2026.12.19: other_origins items are int64 ([`68542d4`](https://github.com/internetdata/sdk-erlang/commit/68542d405f49a78cb912d7d8cbdfb5a6c0594303))
- Middleware: allow_bots sends the User-Agent of 7 more named crawlers ([`abb766f`](https://github.com/internetdata/sdk-erlang/commit/abb766f3aba05c5b59072fff72af1f1a82c49d24))
- Middleware: allow_bots sends the User-Agent of 2 more named crawlers ([`3473e8e`](https://github.com/internetdata/sdk-erlang/commit/3473e8efbdbea4eb935f57a6508756aaf1778324))
- Middleware: allow_bots sends the User-Agent of 4 more named crawlers ([`559a2f7`](https://github.com/internetdata/sdk-erlang/commit/559a2f700c9f9f94e44ce86dd7a25a51322df88e))

## 2.6.0 - 2026-12-16

### Features

- Read where an address is: is_place and place (IP Place) ([`a7658ee`](https://github.com/internetdata/sdk-erlang/commit/a7658ee1e71d3d5d9ecf4f4b86751e9e13eaa4d0))
- Spec 2026.12.16: IP Place's is_place and place ([`3b69550`](https://github.com/internetdata/sdk-erlang/commit/3b6955032285a377ff1626ed2338b172a2a90f97))

### Fixes

- A capped answer's error says the organization's quota is used up ([`e9c2e12`](https://github.com/internetdata/sdk-erlang/commit/e9c2e1222b6cd5d26631e9ba443337ba7856e61c))
- Middleware: allow_bots sends the User-Agent of 9 more named crawlers ([`f9c9b20`](https://github.com/internetdata/sdk-erlang/commit/f9c9b20511933c92fa36dd5f2a3913fa2545306d))

## 2.5.0 - 2026-12-11

### Features

- Read the domains an organization's IP ranges are listed under: ip_ranges.domains and a range's domain ([`8921443`](https://github.com/internetdata/sdk-erlang/commit/89214439e0d6cd869d9d1a61799ddb5418833c48))
- Middleware: allow_bots sends the User-Agent of 9 more named crawlers ([`cf93766`](https://github.com/internetdata/sdk-erlang/commit/cf9376686b719fee0e250a91528dbbd4b7a23090))

## 2.4.0 - 2026-12-10

### Features

- Middleware: warn of an option it does not read, naming the nearest one ([`13efebf`](https://github.com/internetdata/sdk-erlang/commit/13efebf365162155a1c6059acd5331adda7e3fd9))

### Fixes

- Middleware: allow_bots sends the User-Agent of 5 more named crawlers ([`cc7acce`](https://github.com/internetdata/sdk-erlang/commit/cc7acce94efa4e184ed819031606338948bfbd06))
- Five more crawler terms, and five more OAuth host test vectors ([`8726a11`](https://github.com/internetdata/sdk-erlang/commit/8726a11dea3dc5041dcab8deaa5ba60791a6b5fc))

## 2.3.1 - 2026-12-08

### Fixes

- Middleware: allow_bots sends the User-Agent of 36 more named crawlers ([`0c034f1`](https://github.com/internetdata/sdk-erlang/commit/0c034f1af43ae041466ec107b7b95e1b1af97fe2))

## 2.3.0 - 2026-12-07

### Fixes

- Spec 2026.12.06: is_pubproxy names its 90-day window; list and downloads document a 503 ([`d2a880f`](https://github.com/internetdata/sdk-erlang/commit/d2a880f0cee1311bd2a1b19193c418788abca374))
- Middleware: log a spent quota (429 quota_exceeded) once a minute ([`73f427a`](https://github.com/internetdata/sdk-erlang/commit/73f427abc68c55205128676f5d61eed6279d11e7))

## 2.2.0 - 2026-12-05

### Features

- Read whether an address is an ISP proxy: is_ispproxy and ispproxy ([`f4727d9`](https://github.com/internetdata/sdk-erlang/commit/f4727d9b79f0b71cea41a390d1430274e82646c6))

### Fixes

- Docs: a free key answers the basics on its quota, and examples pass a key ([`bd1115e`](https://github.com/internetdata/sdk-erlang/commit/bd1115e3ac48321d98422e940649626d6425ca99))

## 2.1.0 - 2026-12-03

### Features

- Add reverse_ip, reverse_asn, reverse_ns, reverse_mx and a domain's company; deprecate hosted_domains and cohosted_domains ([`e789694`](https://github.com/internetdata/sdk-erlang/commit/e78969484bec219d2b6a625c0d33695c63d9cd44))

## 2.0.0 - 2026-11-29

### Breaking changes

- A capped answer is the error quota_exceeded, with the answer as its result ([`137036c`](https://github.com/internetdata/sdk-erlang/commit/137036c9ae36e4627d1c9ddeb25ed09bbb28ec27))
- Drop trial_expired, and read every member an answer leaves out as absent ([`ddb9157`](https://github.com/internetdata/sdk-erlang/commit/ddb9157aa85dbb8455be74c49972a20b863bbe07))

### Features

- Middleware: a capped lookup fails open and is logged at error level ([`568909f`](https://github.com/internetdata/sdk-erlang/commit/568909f149431659607db07e67fe575ffe983c34))

### Fixes

- Re-pin the spec to 2026.11.29: cap_reached on every answer to a key ([`77a4ccb`](https://github.com/internetdata/sdk-erlang/commit/77a4ccb23c934ecf36610ec59457b62b8bb5da10))

## 1.25.0 - 2026-11-29

### Fixes

- Read a lookup answer without company or abuse ([`2eebefd`](https://github.com/internetdata/sdk-erlang/commit/2eebefdd583bde752dd6cc5378ee1d841d933df3))
- README: what a lookup without a key answers ([`198fe87`](https://github.com/internetdata/sdk-erlang/commit/198fe87444299e305ea98be451195aa282634da8))

## 1.24.0 - 2026-11-28

### Features

- Middleware: allow_bots sends only a crawler's User-Agent, at most four an address ([`5972649`](https://github.com/internetdata/sdk-erlang/commit/59726490fca04bf932fd91f22148d98ad35a1e9a))

### Fixes

- Middleware: a condition on the verdict is no plan gap for a request that sent no agent ([`2dc1a1e`](https://github.com/internetdata/sdk-erlang/commit/2dc1a1e01e39edd971d64ee92d15fc480f9bb39c))
- Middleware: a bogon's answer reports no missing member ([`d9fb0b4`](https://github.com/internetdata/sdk-erlang/commit/d9fb0b463b71723cd614c22e32dc50d89f010b0c))
- Spec 2026.11.27: the free plan's trial is a window, and no comment names a figure ([`ecb7007`](https://github.com/internetdata/sdk-erlang/commit/ecb700741c01a72d8460f91b54f2a0f3c3297b4b))

## 1.23.0 - 2026-11-27

### Fixes

- Read a keyless answer without the AS's type ([`4b63a90`](https://github.com/internetdata/sdk-erlang/commit/4b63a9043e6c0dd6efb48bd142dfbda61fee463c))

## 1.22.0 - 2026-11-26

### Fixes

- Read a keyless answer without the bot, carrier, satellite and service flags ([`dffe008`](https://github.com/internetdata/sdk-erlang/commit/dffe008d55e528fa9b6cf77f3ab93778f9a2b077))

## 1.21.0 - 2026-11-25

### Features

- Send the user agent of the request you are deciding on, and let a verified crawler through the middleware ([`b4924bf`](https://github.com/internetdata/sdk-erlang/commit/b4924bfd41ec72d4fa0044bb6338237bae2842c9))

### Fixes

- Refuse an option no call could use where it is given: the cache's, a downloads limit, the middleware's ([`cca87f9`](https://github.com/internetdata/sdk-erlang/commit/cca87f9412e3ac70027f5ed7f372db6bf1904420))
- Re-pin the spec to 2026.11.25, and test an upper bound on a member the plan lacks ([`b74e54e`](https://github.com/internetdata/sdk-erlang/commit/b74e54e49a088c6780e0161a7eca5f4235177313))

## 1.20.0 - 2026-11-24

### Features

- Match a condition on a list member when any element matches ([`a5b6068`](https://github.com/internetdata/sdk-erlang/commit/a5b60681569e8936ee359e31aa1ab241b1751433))

### Fixes

- Re-pin the spec to 2026.11.23: refuse a seen day that is no date ([`394fce8`](https://github.com/internetdata/sdk-erlang/commit/394fce8892d6a7e9f3a4a5a837a3e47e40368e23))

## 1.19.1 - 2026-11-23

### Fixes

- Refuse a lookup answer without is_bot, which every answer carries ([`22905e0`](https://github.com/internetdata/sdk-erlang/commit/22905e00c92ad458a6524eb61ebd42320d9dc0e4))
- Re-pin the spec to 2026.11.22: a bot's provider for an unverified address ([`2086769`](https://github.com/internetdata/sdk-erlang/commit/20867696b28f7ee3bf92c9a0a837c91f6b2000bc))

## 1.19.0 - 2026-11-22

### Features

- Read is_bot on every plan, and whose bot uses the address on a paid plan ([`4179215`](https://github.com/internetdata/sdk-erlang/commit/41792158c0aeb6dc95d622313d31fd57fe2ff5e0))

## 1.18.1 - 2026-11-21

### Fixes

- Re-pin the spec to 2026.11.20 as republished: 64-bit AS numbers, and the AS's country and RPKI status required ([`9e486d6`](https://github.com/internetdata/sdk-erlang/commit/9e486d65af277e12fd93c564f24d8480baaa8f3c))

## 1.18.0 - 2026-11-20

### Features

- Read a paid domain answer's hosting, co-hosted domains, home page, redirects and backlinks ([`9374a85`](https://github.com/internetdata/sdk-erlang/commit/9374a8581a1358654170caecdc3d0930688d49b3))

## 1.17.3 - 2026-11-20

### Fixes

- Re-pin the spec to 2026.11.20: the free trial without a count or period ([`4b2a070`](https://github.com/internetdata/sdk-erlang/commit/4b2a070ed65fe6728d5f759940fe79f4ba1a9f86))

## 1.17.2 - 2026-11-19

### Fixes

- Cache a spent trial's or a reached cap's answer for a minute at most ([`b6f9e08`](https://github.com/internetdata/sdk-erlang/commit/b6f9e08680ff76a6274942f8a7f52be073122e35))

## 1.17.1 - 2026-11-18

### Fixes

- Re-pin the spec to 2026.11.17 as republished: KEY_OVER_HTTP on the account 403 ([`5157372`](https://github.com/internetdata/sdk-erlang/commit/51573728a2a0aed6dc0779b2ac98e01f98e937e9))

## 1.17.0 - 2026-11-17

### Features

- Read cap_reached on a paid answer past its overage cap ([`37d4199`](https://github.com/internetdata/sdk-erlang/commit/37d41994da747f7b5a72ef74303dd32560b71d92))

## 1.16.0 - 2026-11-16

### Features

- Read an AS's rank, neighbors and hosted domains, and the plan's name ([`0ac2da3`](https://github.com/internetdata/sdk-erlang/commit/0ac2da3c82eb336098943f5d15afe04b0dcab518))

## 1.15.0 - 2026-11-15

### Features

- Release: stop before the GitHub Release when hex.pm only stages the publish ([`54f7268`](https://github.com/internetdata/sdk-erlang/commit/54f72685e3ce028926a26d084f8f06abfa2fe0a9))
- Read hosted_domains' 10 most popular domains ([`c0c52cf`](https://github.com/internetdata/sdk-erlang/commit/c0c52cfc062e8b47c819b6af64db3b9e144d785f))

## 1.14.1 - 2026-11-14

### Fixes

- Re-pin the spec to 2026.11.13 as republished: the ip.lookup scope 403 ([`3f2b058`](https://github.com/internetdata/sdk-erlang/commit/3f2b0584043d802878db4059c1517e82dbe41551))

## 1.14.0 - 2026-11-14

### Features

- Add the framework middleware core ([`9c32d0d`](https://github.com/internetdata/sdk-erlang/commit/9c32d0d4ad4668b9ce380f96c708f2c1e2bb5f5b))

## 1.13.0 - 2026-11-13

### Features

- Default to https://api.internetdata.io, signing in at its apex ([`f3f031d`](https://github.com/internetdata/sdk-erlang/commit/f3f031d3cfe762a48a5e3fba4e7dcecab05dac51))
- Look up addresses, ASes and domains: lookup, lookup_batch, lookup_asn and lookup_domain ([`3868d8b`](https://github.com/internetdata/sdk-erlang/commit/3868d8b062a1e60e3531f6da9bdf1c1131a30e7b))

## 1.12.1 - 2026-11-09

### Fixes

- Re-pin the spec to 2026.11.08: the token and revoke descriptions ([`9469e09`](https://github.com/internetdata/sdk-erlang/commit/9469e09293c5fb37e2123986663cc792a1a29ab8))

## 1.12.0 - 2026-11-07

### Features

- Download a named build: database_download_url/4, database_download/5 and database_download_bytes/4 take build ([`564c7ce`](https://github.com/internetdata/sdk-erlang/commit/564c7ce63a0edc88d384fe633c39d5b0696e3f30))

## 1.11.6 - 2026-11-06

### Fixes

- Re-pin the spec to 2026.11.05: the download's build parameter ([`a99cb55`](https://github.com/internetdata/sdk-erlang/commit/a99cb5594e20e4292bbef8af1d7e702e9837271f))

## 1.11.5 - 2026-11-03

### Fixes

- Re-pin the spec to 2026.11.02: ID and IDs in its descriptions ([`3192b48`](https://github.com/internetdata/sdk-erlang/commit/3192b4879adf63fb661e9a6f85db18958bdfa5c4))
- Write ID and IDs in prose, never id or ids ([`f739791`](https://github.com/internetdata/sdk-erlang/commit/f739791a281520a595c1e37a531d6ec0e754738b))

## 1.11.4 - 2026-10-30

### Fixes

- Refuse a checksum answer without its ID or format ([`8505274`](https://github.com/internetdata/sdk-erlang/commit/85052742eb233cb4931aee1b8998367d279dd35c))

## 1.11.3 - 2026-10-29

### Fixes

- Refuse a date or date-time member that is not RFC 3339 ([`9e50fd4`](https://github.com/internetdata/sdk-erlang/commit/9e50fd44193117ac2143ccd3e868921330f17e8d))

## 1.11.2 - 2026-10-21

### Fixes

- Re-pin the spec to 2026.10.21: a 403 for a refused address ([`d282549`](https://github.com/internetdata/sdk-erlang/commit/d28254979e291b9bd69d8786a867ae78ee5eccb9))

## 1.11.1 - 2026-10-18

### Fixes

- Re-pin the spec to 2026.10.18: client_id_issued_at is int64 ([`60789c1`](https://github.com/internetdata/sdk-erlang/commit/60789c1db68185a8556d897e7a9f633e9133a171))

## 1.11.0 - 2026-10-18

### Features

- Add oauth_register, for RFC 7591 dynamic client registration ([`613d6d8`](https://github.com/internetdata/sdk-erlang/commit/613d6d843f85ea717983fe2d75e5c9d96d7352b1))

## 1.10.2 - 2026-10-18

### Fixes

- Take false and nil as no API key ([`604ff01`](https://github.com/internetdata/sdk-erlang/commit/604ff013b39dab2f8ac3623bbf187827f5d71d9d))

## 1.10.1 - 2026-10-17

### Fixes

- Refuse a database answer whose member has the wrong type ([`6ddf406`](https://github.com/internetdata/sdk-erlang/commit/6ddf406ec9e0cde0a263af2e67f458c78acc1464))

## 1.10.0 - 2026-10-17

### Features

- Re-pin the spec to 2026.10.16: dynamic client registration ([`ee0654a`](https://github.com/internetdata/sdk-erlang/commit/ee0654afbefb82dfcf16d334f2ca28f4728a1293))

## 1.9.5 - 2026-10-16

### Fixes

- Re-pin the spec to 2026.10.15: three descriptions in US spelling ([`a846cfb`](https://github.com/internetdata/sdk-erlang/commit/a846cfbdf1901f033ff1b0e3295b01342f46230c))

## 1.9.4 - 2026-10-15

### Fixes

- Retry an unreadable answer to OAuth discovery and device authorization ([`afd627d`](https://github.com/internetdata/sdk-erlang/commit/afd627d59c4866cfc7b4986f3bdfa8e0ca0ab3a5))

## 1.9.3 - 2026-10-13

### Fixes

- Re-pin the spec to 2026.10.13: Open databases come with a license ([`f629df2`](https://github.com/internetdata/sdk-erlang/commit/f629df22e42d6b40dd0c66087c93a369a96c7054))

## 1.9.2 - 2026-10-11

### Fixes

- Read Retry-After as digits or an RFC 9110 date in GMT, never crashing ([`55295d2`](https://github.com/internetdata/sdk-erlang/commit/55295d2efe88a5b34a2c92759d223cc5b7173cca))
- Trim the key and refuse a control character in it; retry an unreadable 2xx ([`6e7bd62`](https://github.com/internetdata/sdk-erlang/commit/6e7bd620efe62dbc36357d60a06df1efa191ebe6))

## 1.9.1 - 2026-10-10

### Fixes

- Re-pin the spec to 2026.10.09: rotating a key needs apikeys.reveal ([`48f45af`](https://github.com/internetdata/sdk-erlang/commit/48f45afcde9282a3480580ce52c8b02cc63c2fff))

## 1.9.0 - 2026-10-09

### Features

- Re-pin the spec to 2026.10.08, adding the Open databases' open flag ([`e42f80d`](https://github.com/internetdata/sdk-erlang/commit/e42f80db1dbed6b877cff0e26a40f1a1ecdca5a3))

## 1.8.2 - 2026-10-05

### Fixes

- Hand a 503 to the client's retries at once on OTP 28.4 and later ([`bdcb291`](https://github.com/internetdata/sdk-erlang/commit/bdcb29190b3cd105ec1e668e1af87968b741c097))

## 1.8.1 - 2026-10-04

### Fixes

- Re-pin the spec to 2026.10.03: metadata needs no license ([`09e9e8d`](https://github.com/internetdata/sdk-erlang/commit/09e9e8d0c38e2c991dc47828ccbcab5943428612))

## 1.8.0 - 2026-09-30

### Features

- Add the authorization code sign-in, with PKCE ([`9383997`](https://github.com/internetdata/sdk-erlang/commit/9383997a59d81cb0c76d080eb6e2091be000541b))

## 1.7.0 - 2026-09-27

### Features

- Re-pin the spec to 2026.09.26, adding its evaluation-sample fields ([`4f8c7a6`](https://github.com/internetdata/sdk-erlang/commit/4f8c7a6ffd7a5a723af14e9f35a082b0a3838783))

## 1.6.1 - 2026-09-23

### Fixes

- Drop every trailing slash, and refuse impossible timeouts ([`6ce736d`](https://github.com/internetdata/sdk-erlang/commit/6ce736d6c0456a4ca13f3489743773dafe9e37d2))
