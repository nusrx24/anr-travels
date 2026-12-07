// Search fields stored on each booking document so staff can search across
// trips with bounded, indexed collection-group queries.
//
// Source of truth: every value here is DERIVED from fields that never change
// after booking (passenger name, phone, booking ID, and the opened trip's
// departure time, which is fixed once the trip opens). Status filters use the
// booking's own live `status` / `refundStatus` fields, so nothing can drift.
//
// The Flutter client builds queries with the SAME normalisation
// (lib/search/booking_search.dart); test/search_vectors.json keeps both
// implementations in agreement.

export const SEARCH_VERSION = 1;
const WORD_PREFIX_MAX = 20;
const NAME_PREFIX_MAX = 40;
const SRI_LANKA_OFFSET_MS = (5 * 60 + 30) * 60 * 1000;

export type SearchFields = {
  searchTokens: string[];
  departureAt: unknown;
  departureDay: string;
  searchVersion: number;
};

/**
 * Lowercase and collapse whitespace, so "  Mohamed   ALI " → "mohamed ali".
 * @param {string} name Passenger name.
 * @return {string} Normalised name.
 */
export function normaliseName(name: string): string {
  return name.toLowerCase().replace(/\s+/g, " ").trim();
}

/**
 * Words of a normalised name, split on spaces and common punctuation.
 * @param {string} normalised Output of normaliseName.
 * @return {string[]} Words.
 */
export function nameWords(normalised: string): string[] {
  return normalised.split(/[\s.,'’()/-]+/).filter((w) => w.length > 0);
}

/**
 * The 6-character reference read out to passengers: last 6 characters of
 * the booking document ID, uppercased.
 * @param {string} bookingId Booking document ID.
 * @return {string} Short reference.
 */
export function shortRef(bookingId: string): string {
  return bookingId.slice(-6).toUpperCase();
}

/**
 * The Sri Lankan calendar day (YYYY-MM-DD) of an instant.
 * @param {number} ms UTC milliseconds.
 * @return {string} Sri Lankan date.
 */
export function sriLankaDay(ms: number): string {
  return new Date(ms + SRI_LANKA_OFFSET_MS).toISOString().slice(0, 10);
}

/**
 * Search tokens. A name query matches when it is the start of the full
 * name or the start of any single word (minimum 2 characters).
 * @param {string} bookingId Booking document ID.
 * @param {string} passengerName Saved passenger name.
 * @param {string} phone Saved normalised phone (+94XXXXXXXXX).
 * @return {string[]} Sorted, unique tokens.
 */
export function searchTokens(
  bookingId: string, passengerName: string, phone: string,
): string[] {
  const tokens = new Set<string>();
  const name = normaliseName(passengerName);
  for (let i = 2; i <= Math.min(name.length, NAME_PREFIX_MAX); i++) {
    tokens.add("n:" + name.slice(0, i));
  }
  for (const word of nameWords(name)) {
    for (let i = 2; i <= Math.min(word.length, WORD_PREFIX_MAX); i++) {
      tokens.add("n:" + word.slice(0, i));
    }
  }
  tokens.add("p:" + phone);
  tokens.add("r:" + shortRef(bookingId));
  tokens.add("id:" + bookingId);
  return [...tokens].sort();
}

/**
 * All search fields for a booking.
 * @param {string} bookingId Booking document ID.
 * @param {string} passengerName Saved passenger name.
 * @param {string} phone Saved normalised phone.
 * @param {Object} departureAt Trip departure Timestamp (stored as-is).
 * @param {number} departureMs Trip departure in UTC milliseconds.
 * @return {SearchFields} Fields to merge into the booking document.
 */
export function bookingSearchFields(
  bookingId: string, passengerName: string, phone: string,
  departureAt: unknown, departureMs: number,
): SearchFields {
  return {
    searchTokens: searchTokens(bookingId, passengerName, phone),
    departureAt,
    departureDay: sriLankaDay(departureMs),
    searchVersion: SEARCH_VERSION,
  };
}
