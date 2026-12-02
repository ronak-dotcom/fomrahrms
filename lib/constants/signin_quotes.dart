/// The line on the sign-in screen, one per month (Ronak, 2 Dec 2026).
///
/// Management edits them in Settings > Sign-in quotes; they are stored in the
/// signin_quotes table. These are the starting set, and what the screen shows
/// if the stored ones can't be read (no connection yet, for instance).
const kDefaultSigninQuotes = <int, String>{
  1: 'Every great layout starts with people who believe in it. Thank you for being one of them.',
  2: 'Your work today helps a family find their plot of land tomorrow.',
  3: 'Every new layout we open is a new chance for you to grow with us.',
  4: 'Good teams, like good land, grow stronger with care.',
  5: 'Take pride in your work. Families remember the people who helped them.',
  6: 'Your ideas shape our layouts as much as the plans do.',
  7: 'Look after yourself. A rested team builds better communities.',
  8: 'Every plot we hand over carries a little of your effort.',
  9: 'Learn something new this month. Growth is the best layout of all.',
  10: "Thank you for showing up. Our customers' dreams rest on your work.",
  11: 'Small things done well every day make a lasting community.',
  12: 'Celebrate the year you helped build, and the people you built it with.',
};

const kMonthNames = <String>[
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];
