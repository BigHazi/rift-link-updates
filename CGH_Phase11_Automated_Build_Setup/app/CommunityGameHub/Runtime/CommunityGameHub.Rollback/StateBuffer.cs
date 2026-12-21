using System.Security.Cryptography;

namespace CommunityGameHub.Rollback;

public sealed class StateBuffer
{
    private readonly SortedDictionary<int, StateSnapshot> _states = new();
    private readonly int _capacity;
    public StateBuffer(int capacity = 240)
    {
        if (capacity < 2) throw new ArgumentOutOfRangeException(nameof(capacity));
        _capacity = capacity;
    }
    public StateSnapshot Save(int frame, byte[] state)
    {
        var copy = state.ToArray();
        var checksum = Convert.ToHexString(SHA256.HashData(copy));
        var snapshot = new StateSnapshot(frame, copy, checksum);
        _states[frame] = snapshot;
        while (_states.Count > _capacity) _states.Remove(_states.Keys.First());
        return snapshot;
    }
    public bool TryGet(int frame, out StateSnapshot snapshot) => _states.TryGetValue(frame, out snapshot);
    public void PruneBefore(int frame)
    {
        foreach (var key in _states.Keys.Where(k => k < frame).ToArray()) _states.Remove(key);
    }
}
