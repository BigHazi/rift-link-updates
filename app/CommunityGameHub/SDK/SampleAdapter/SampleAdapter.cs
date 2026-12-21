using CommunityGameHub.SDK;

// Deliberately non-functional sample: replace TODOs with supported game API hooks.
// Do not use process memory writes or undocumented injection as a substitute.
public sealed class SampleAdapter : IGameAdapter
{
    public string AdapterId => "sample.custom";
    public string AdapterVersion => "0.1.0";
    public AdapterCapabilities GetCapabilities() => new AdapterCapabilities
    {
        FrameIndexedInput = false,
        DeterministicFrameAdvance = false,
        StateCapture = false,
        StateRestore = false,
        StateChecksum = false
    };
    public bool Initialize(GameContext context) => false;
    public byte[] CaptureState(int frame) => throw new System.NotImplementedException();
    public bool RestoreState(int frame, byte[] state) => false;
    public void SetInput(int player, int frame, byte[] input) => throw new System.NotImplementedException();
    public void AdvanceFrame(int frame) => throw new System.NotImplementedException();
    public byte[] GetStateChecksum(int frame) => throw new System.NotImplementedException();
    public void Shutdown() { }
}
