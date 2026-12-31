# Million Miler: flights from United, by themselves

An iPhone Shortcut takes the trips in the United app, finds each one's eTicket
receipts in Apple's Mail app by confirmation code, and sends them to the
Worker's `/miles-flights`. The app copies the flights into the United log the
next time it's opened.

- The newest receipt says what a trip is now, so a change replaces the old
  flights. A trip United no longer lists comes out, unless it has begun.
- Only trips with a traveler whose first name starts with the account's first
  name are kept.
- Award and Basic Economy come from the receipt's fare class. Award
  flights and flights on partner airlines are left out.
- A trip with no receipt in Mail adds nothing. To get at least its first flight, add
  the rest of the United app's details to the first line of step 4:
  `trip|Record Locator|Flight Number|Origin Code|Destination Code|Departure Time|First Name`.
- A flight marked *Check this* doesn't count until you tap **Count it**: one that ends
  in a different city from where the next leaves, a ticket paid with miles
  in a class that isn't a known award, or a flight with no receipt that isn't in
  the app's United schedule.
- A flight you added by hand is taken over, so it follows the trip too.
- An upcoming flight you remove comes back while United still lists it. One already
  flown stays removed.

The Worker reads the receipts and keeps only the flights: no names, codes, ticket
numbers or payment details.

## Building it (once)

The mail account United writes to must be in Apple's **Mail** app. In the app:
**Million Miler → Automatic flights → Copy my key**.

In Shortcuts, make a **New Shortcut** named `Million Miler`:

1. **My trips** (United). Tap **>** and turn off **Show When Run**.
2. **Repeat with Each**, over *My trips*. Steps 3 and 4 go inside it.
3. **Find Message** (the Mail one). Filters: **Subject** *contains* `eTicket`, and **Subject**
   *contains* the *Repeat Item* variable set to **Record Locator**. **Sort by** Date
   Received, latest first. **Limit** 3.
4. **Text**, two lines. Type `trip|` in lowercase, then insert the *Repeat Item*
   variable, tapped and set to **Record Locator**. On the second line insert the
   *Message* variable set to **Body**. Inserted variables show as blue bubbles;
   typing their names doesn't work.
5. After **End Repeat**, **Get Contents of URL**:
   `https://seats-proxy.erikchardin.workers.dev/miles-flights`. Set **Method** to
   `POST`. Under **Headers** add `Authorization` with the value `Bearer `, then your
   key. Set **Request Body** to `JSON` and add a **Text** field `flights`, whose
   value is *Repeat Results*.
6. **Show Notification** with *Contents of URL*. Tap play and allow what it asks.
   Once it works, this step can go.

Then **Automation → + → Time of Day**, daily, **Run Immediately**, running
`Million Miler`. Pick a time you're usually using the phone.

## When a receipt can't be read

Mail on the iPhone sometimes shows one email's text under another's subject. The
message then lists the trip's code under "couldn't be read". Move the original
receipt to the Inbox in the mail provider's own app, give the phone a little while
to catch up, and run the Shortcut again. A forwarded copy doesn't work: Shortcuts gets
only the top of it. Failing that, add the flights by hand.
