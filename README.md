# Spendable

**An Android app that tells you how much money is really yours to spend until your next salary.**

> [!WARNING]
> **Made with zero manual code: 100% written by Claude (Anthropic's AI).** It has automated tests, but no professional has reviewed it. It reads your SMS and handles money, so **use it at your own risk** and check its numbers against your bank apps. Not financial advice. No warranty.

![My bank apps show ₹1,70,000. I can really spend ₹18,400.](docs/images/1-headline.png)

## The problem

Salary goes into one account. Money is spread across savings accounts, credit cards, an overdraft, and udhaar with friends. Every bank app shows its own balance, so the total looks bigger than it is.

![Money spread over 14 places](docs/images/2-places.png)

![Before salary, ₹73,300 leaves in 8 payments](docs/images/3-before-salary.png)

![Where it goes wrong today](docs/images/4-problems.png)

## What the app does

![The idea: one app that works it out for me](docs/images/5-idea.png)

- **Private:** everything stays on your phone. No sign-up, no server, and no internet permission.
- **Automatic:** it reads bank SMS by itself. If it can't read an SMS, it asks you instead of guessing.
- **One number:** *Spendable until salary*, with every deduction explained.

*All names and numbers above are an invented example. The same example as one web page: [docs/example.html](docs/example.html) (download it and open it in a browser).*

## Try it

- **Run the tests:** install [Flutter](https://docs.flutter.dev/get-started/install), then run `cd engine && dart test`.
- **Put it on a phone:** build the APK and install it ([app/README.md](app/README.md)).
- **Full steps:** [docs/testing.md](docs/testing.md) covers all tests, trying your own SMS export on a Mac, and a checklist for the phone.

## More

| | |
|---|---|
| [Features](docs/features.md) | Every screen, the banks covered, and what's missing |
| [Architecture](docs/architecture.md) | How the code is laid out, and how to add a bank format or a screen |
| [Correctness contract](docs/correctness-contract.md) | The exact money rules |
| [Roadmap](docs/roadmap.md) | Remaining work |

**Contributing:** turn on the secret scan once (`brew install gitleaks`, then `git config core.hooksPath .githooks`). Never commit real SMS, exports, backups or signing keys. Test messages must be invented.

**Licence:** [GNU AGPL-3.0](LICENSE). Most bank SMS formats are ported from [PennyWise](https://github.com/sarim2000/pennywiseai-tracker) (also AGPL-3.0), credited in `engine/lib/src/parse/templates.dart`.
