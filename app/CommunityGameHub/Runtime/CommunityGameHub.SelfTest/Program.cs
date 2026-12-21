using CommunityGameHub.Rollback;

static void Assert(bool condition, string message)
{
    if (!condition) throw new Exception("SELF-TEST FAILED: " + message);
}

var original = new FrameInput(2, 42, new byte[] { 1, 0, 1 });
var decoded = PacketCodec.Decode(PacketCodec.Encode(original));
Assert(decoded.Player == 2 && decoded.Frame == 42 && decoded.Data.SequenceEqual(original.Data), "packet round trip");

var timeline = new InputTimeline();
var predicted = timeline.GetOrPredict(1, 0, 2);
Assert(predicted.Predicted && predicted.Data.SequenceEqual(new byte[] { 0, 0 }), "zero input prediction");
timeline.StoreActual(new FrameInput(1, 0, new byte[] { 1, 0 }));
var actual = timeline.GetOrPredict(1, 0, 2);
Assert(!actual.Predicted && actual.Data[0] == 1, "actual input replaces prediction");

var states = new StateBuffer(2);
states.Save(0, new byte[] { 1 });
states.Save(1, new byte[] { 2 });
states.Save(2, new byte[] { 3 });
Assert(!states.TryGet(0, out _), "oldest state pruned");

if (!states.TryGet(2, out var latest))
    throw new Exception("SELF-TEST FAILED: newest state retained");

Assert(latest.Checksum.Length == 64, "SHA-256 checksum");

Console.WriteLine("PASS: packet codec, input prediction/replacement, bounded state history, checksum.");
Console.WriteLine("NOTE: this validates SDK primitives only; no real game adapter or online session was tested.");
