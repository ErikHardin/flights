# Million Miler: flights from United, by themselves

An iPhone Shortcut takes the trips in the United app, finds each one's eTicket
receipts in Apple's Mail app by confirmation code, and sends them to the
Worker's `/miles-flights`. The app copies the flights into the United log the
next time it's opened.

- The newest receipt says what a trip is now, so a change replaces the old
  flights. A trip United no longer lists comes out, unless it has begun.
- Only trips with a traveler whose first name starts with the account's first
  name are kept.
- Award and Basic Economy come from the receipt's fare class.
- A trip with no receipt in Mail gets its first flight only, all the United app gives.
- A flight marked *Check this* doesn't count until you tap **Count it**: one that ends
  in a different city from where the next leaves, a ticket paid with miles
  in a class that isn't a known award, or a flight with no receipt that isn't in
  the app's United schedule.
- A flight you remove isn't added again.

The Worker reads the receipts and keeps only the flights: no names, codes, ticket
numbers or payment details.

## Building it (once)

The mail account United writes to must be in Apple's **Mail** app. In the app:
**Million Miler → Automatic flights → Copy my key**.

In Shortcuts, make a **New Shortcut** named `Million Miler`:

1. **My trips** (United). Tap **>** and turn off **Show When Run**.
2. **Repeat with Each**, over *My trips*. Steps 3 and 4 go inside it.
3. **Find Message** (the Mail one). Filters: **Subject** *contains* `eTicket`, and **Body**
   *contains* the *Repeat Item* variable set to **Record Locator**. **Sort by** Date
   Received, latest first. **Limit** 3.
4. **Text**, two lines. The first, with no spaces around the bars, is
   `trip|Record Locator|Flight Number|Origin Code|Destination Code|Departure Time|First Name`:
   type `trip` and the bars; each name is the *Repeat Item* variable set to that
   detail. The second line is the *Message* variable set to **Body**.
5. After **End Repeat**, **Get Contents of URL**:
   `https://seats-proxy.erikchardin.workers.dev/miles-flights`. Set **Method** to
   `POST`. Under **Headers** add `Authorization` with the value `Bearer `, then your
   key. Set **Request Body** to `JSON` and add a **Text** field `flights`, whose
   value is *Repeat Results*.
6. **Show Notification** with *Contents of URL*. Tap play and allow what it asks.
   Once it works, this step can go.

Then **Automation → + → Time of Day**, daily, **Run Immediately**, running
`Million Miler`. Pick a time you're usually using the phone.
