import { subscriptionIdentity, ownerMissing, identitySet, ownerAck, ownerSave, ownerDelete } from "./owner-rpc.uc";
import { captureStart, capturePoll, captureCancel } from "./owner-capture-rpc.uc";

function bind(buildCtx, args, handler) {
	return { args: args, call: function(req) { return handler(buildCtx(), req.args); } };
}

function ownerMethods(buildCtx) {
	return {
		subscription_identity: bind(buildCtx, { sub: "" }, subscriptionIdentity),
		subscription_owner_missing: bind(buildCtx, {}, ownerMissing),
		subscription_identity_set: bind(buildCtx, { sub: "", identity: "" }, identitySet),
		subscription_owner_ack: bind(buildCtx, { sub: "" }, ownerAck),
		subscription_owner_save: bind(buildCtx, { sub: "", headers: [], source: "", token: "" }, ownerSave),
		subscription_owner_delete: bind(buildCtx, { sub: "" }, ownerDelete),
		owner_capture_start: bind(buildCtx, { sub: "" }, captureStart),
		owner_capture_poll: bind(buildCtx, { token: "" }, capturePoll),
		owner_capture_cancel: bind(buildCtx, { token: "" }, captureCancel),
	};
}

export { ownerMethods };
