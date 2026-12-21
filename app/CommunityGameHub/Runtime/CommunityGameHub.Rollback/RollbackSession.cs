namespace CommunityGameHub.Rollback;

/// <summary>
/// Minimal rollback coordinator. The game adapter remains responsible for deterministic simulation
/// and complete state serialization. Calls are expected on one simulation thread.
/// </summary>
public sealed class RollbackSession
{
    private readonly IRollbackGameAdapter _game;
    private readonly INetworkTransport _transport;
    private readonly IFrameInputSource _localInput;
    private readonly IFrameObserver? _observer;
    private readonly InputTimeline _timeline = new();
    private readonly StateBuffer _states;
    private readonly int[] _players;
    private readonly int _localPlayer;
    private readonly int _inputSize;
    private readonly int _maxRollbackFrames;
    private int _currentFrame;

    public int CurrentFrame => _currentFrame;
    public event Action<FrameInput>? RemoteInputReceived;

    public RollbackSession(IRollbackGameAdapter game, INetworkTransport transport,
        IFrameInputSource localInput, int localPlayer, IEnumerable<int> players,
        int inputSize, int maxRollbackFrames = 8, IFrameObserver? observer = null)
    {
        if (inputSize <= 0 || maxRollbackFrames < 1) throw new ArgumentOutOfRangeException();
        _game = game; _transport = transport; _localInput = localInput; _localPlayer = localPlayer;
        _players = players.Distinct().ToArray();
        if (!_players.Contains(localPlayer) || _players.Length < 2) throw new ArgumentException("Players must include local player and at least one peer.");
        _inputSize = inputSize; _maxRollbackFrames = maxRollbackFrames; _observer = observer;
        _states = new StateBuffer(maxRollbackFrames + 3);
        _transport.PacketReceived += HandlePacket;
        _states.Save(-1, _game.CaptureState(-1));
    }

    public void Advance()
    {
        int frame = _currentFrame;
        var local = new FrameInput(_localPlayer, frame, _localInput.ReadLocalInput(_localPlayer, frame));
        if (local.Data.Length != _inputSize) throw new InvalidOperationException("Local input size differs from configured input size.");
        _timeline.StoreActual(local);
        _transport.Send(PacketCodec.Encode(local));

        foreach (int player in _players)
        {
            var input = player == _localPlayer ? local : _timeline.GetOrPredict(player, frame, _inputSize);
            _game.SetInput(player, frame, input.Data);
        }
        _states.Save(frame - 1, _game.CaptureState(frame - 1));
        _game.AdvanceFrame(frame);
        _currentFrame++;
        _observer?.OnFrameAdvanced(frame, false);
    }

    private void HandlePacket(ReadOnlyMemory<byte> packet)
    {
        FrameInput incoming;
        try { incoming = PacketCodec.Decode(packet.Span); }
        catch (InvalidDataException) { return; }
        if (incoming.Player == _localPlayer || !_players.Contains(incoming.Player) || incoming.Data.Length != _inputSize)
            return;

        var old = _timeline.GetOrPredict(incoming.Player, incoming.Frame, _inputSize);
        _timeline.StoreActual(incoming);
        RemoteInputReceived?.Invoke(incoming);

        bool differs = old.Predicted && !old.Data.SequenceEqual(incoming.Data);
        if (!differs || incoming.Frame >= _currentFrame || _currentFrame - incoming.Frame > _maxRollbackFrames)
            return;
        if (!_states.TryGet(incoming.Frame - 1, out var restore))
            return;

        int resumeAt = _currentFrame;
        _observer?.OnRollback(resumeAt, incoming.Frame);
        _game.RestoreState(incoming.Frame - 1, restore.Data);
        for (int frame = incoming.Frame; frame < resumeAt; frame++)
        {
            foreach (int player in _players)
            {
                var input = _timeline.GetOrPredict(player, frame, _inputSize);
                _game.SetInput(player, frame, input.Data);
            }
            _game.AdvanceFrame(frame);
            _states.Save(frame, _game.CaptureState(frame));
            _observer?.OnFrameAdvanced(frame, true);
        }
    }

    public void Dispose()
    {
        _transport.PacketReceived -= HandlePacket;
        _timeline.PruneBefore(_currentFrame - _maxRollbackFrames);
        _states.PruneBefore(_currentFrame - _maxRollbackFrames);
    }
}
