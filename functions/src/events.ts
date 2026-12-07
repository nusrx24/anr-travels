import {FieldValue} from "firebase-admin/firestore";
import {shortRef} from "./booking_search";

/**
 * Fields shared by every booking history event
 * (`trips/{tripId}/bookings/{bookingId}/events/{eventId}`).
 *
 * Everything here comes from the authenticated server context and saved
 * data, never from the client. `actorName` is the staff member's name at
 * the time of the action, kept next to the stable `actorUid` so history stays
 * readable after a rename or after access is turned off. Events are written
 * in the same transaction as the change they describe, under deterministic
 * IDs, so a retried request can never add a second event.
 * @param {Object} p Context of the action.
 * @return {Object} Common event fields.
 */
export function eventBase(p: {
  actorUid: string;
  staff: Record<string, unknown>;
  tripId: string;
  bookingId: string;
  passengerName: unknown;
}): Record<string, unknown> {
  return {
    category: "booking",
    tripId: p.tripId,
    bookingId: p.bookingId,
    shortRef: shortRef(p.bookingId),
    passengerName: typeof p.passengerName === "string" ?
      p.passengerName : null,
    actorUid: p.actorUid,
    actorName: typeof p.staff.name === "string" && p.staff.name.trim() ?
      p.staff.name : null,
    at: FieldValue.serverTimestamp(),
  };
}
