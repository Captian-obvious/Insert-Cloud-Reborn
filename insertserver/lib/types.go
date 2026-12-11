package lib

import (
	"encoding/binary"
	"math"
)

type Color3Value [3]float32
type NumberRangeValue [2]float32
type Vector2Value [2]float32
type Vector3Value [3]float32
type RGBColorValue [3]uint8
type PhysicalProperties [6]float32
type Vector3Wrapper struct {
	Vector3 Vector3Value `json:"vector3"`
}
type CFrameValue struct {
	Position Vector3Wrapper `json:"position"`
	Rotation [9]float32     `json:"rotation"`
}

type UDim struct {
	Scale  float32 `json:"scale"`
	Offset int     `json:"offset"`
}
type UDim2 struct {
	X UDim `json:"x"`
	Y UDim `json:"y"`
}
type Font struct {
	FontFamily string `json:"family"`
	FontWeight int    `json:"weight"`
	FontStyle  int    `json:"style"`
}
type Rect struct {
	Position1 Vector2Value `json:"pos1"`
	Position2 Vector2Value `json:"pos2"`
}
type Ray struct {
	Origin    Vector3Value `json:"origin"`
	Direction Vector3Value `json:"direction"`
}
type NumberSequenceKeypoint struct {
	Keypoint [3]float32 `json:"nskp"`
}
type ColorSequenceKeypointValue struct {
	Color Color3Value `json:"color3"`
	Time  float32     `json:"t"`
}
type ColorSequenceKeypoint struct {
	Keypoint ColorSequenceKeypointValue `json:"cskp"`
}

type Quaternion struct {
	X float32 `json:"x"`
	Y float32 `json:"y"`
	Z float32 `json:"z"`
	W float32 `json:"w"`
}
type Property struct {
	Type    string `json:"type"`
	Value   any    `json:"value"`
	Encoded bool   `json:"enc,omitempty"`
	Ctype   string `json:"ctyp,omitempty"`
}
type Attribute struct {
	Type  string `json:"type"`
	Value any    `json:"value"`
}
type Chunk struct {
	InternalId       int
	Header           [4]byte
	Data             []byte
	CompressedSize   uint32
	DecompressedSize uint32
}
type Instance struct {
	Attributes map[string]Attribute `json:"attributes"`
	ClassId    int                  `json:"ClassId"`
	ClassName  string               `json:"ClassName"`
	Ref        int                  `json:"Ref"`
	Properties map[string]Property  `json:"properties"`
	Tags       []string             `json:"tags"`
	Children   []*Instance          `json:"children"`
}
type ClassRefEntry struct {
	Name   string `json:"Name"`
	Refs   []int  `json:"Refs"`
	Sizeof int    `json:"Sizeof"`
}
type RBXM struct {
	Metadata      map[string]any  `json:"metadata"`
	SharedStrings []string        `json:"sharedStrings"`
	StringHashes  []string        `json:"stringHashes,omitempty"`
	ClassCount    uint32          `json:"classCount"`
	InstanceCount uint32          `json:"instanceCount"`
	ClassRef      []ClassRefEntry `json:"classRef"`
	InstRef       []*Instance     `json:"instRef"`
	Tree          []*Instance     `json:"tree"`
}

func transformInt(x int) int {
	return (x >> 1) ^ -(x & 1)
}
func rbxF32(x uint32) float32 {
	//x = ((x >> 1) | ((x & 1) << 31)) & 0xFFFFFFFF
	return math.Float32frombits((x >> 1) | (x << 31))
}
func RbxString(data *Stream) string {
	var length uint32
	data.ReadNumber(binary.LittleEndian, &length)
	return string(data.Read(int(length), true))
}
func Int32(data *Stream) int {
	var readFromFile uint32
	data.ReadNumber(binary.BigEndian, &readFromFile)
	return transformInt(int(readFromFile))
}
func Int64(data *Stream) int {
	var readFromFile uint64
	data.ReadNumber(binary.BigEndian, &readFromFile)
	return transformInt(int(readFromFile))
}
func Float32(data *Stream) float32 {
	var readFromFile uint32
	data.ReadNumber(binary.BigEndian, &readFromFile)
	return PurifyFloat32Value(rbxF32(readFromFile))
}
func Float64(data *Stream) float64 {
	var readFromFile float64
	data.ReadNumber(binary.LittleEndian, &readFromFile)
	return readFromFile
}

func InterleaveArrayWithSize(data *Stream, count int, sizeof int) *Stream {
	if count < 0 {
		return newStream([]byte{0}, false)
	}
	raw := data.Read(count*sizeof, true)
	out := make([]byte, 0, count*sizeof)
	for i := 0; i < count; i++ {
		for s := 0; s < sizeof; s++ {
			out = append(out, raw[i+count*s])
		}
	}
	return newStream(out, false)
}

func unsignedIntArray(data *Stream, count int, endian binary.ByteOrder) []uint32 {
	if count < 1 {
		return []uint32{}
	}
	strings := InterleaveArrayWithSize(data, count, 4)
	values := make([]uint32, count)
	strings.ReadNumber(endian, &values)
	return values
}
func Int32Array(data *Stream, count int) []int {
	if count < 1 {
		return []int{}
	}
	strings := InterleaveArrayWithSize(data, count, 4)
	values := make([]int, count)
	for i := 0; i < count; i++ {
		var readFromFile uint32
		strings.ReadNumber(binary.BigEndian, &readFromFile)
		values[i] = transformInt(int(readFromFile))
	}
	return values
}
func Int64Array(data *Stream, count int) []int {
	if count < 1 {
		return []int{}
	}
	strings := InterleaveArrayWithSize(data, count, 8)
	values := make([]int, count)
	for i := 0; i < count; i++ {
		var readFromFile uint64
		strings.ReadNumber(binary.BigEndian, &readFromFile)
		values[i] = transformInt(int(readFromFile))
	}
	return values
}
func RbxF32Array(data *Stream, count int) []float32 {
	if count < 1 {
		return []float32{}
	}
	strings := InterleaveArrayWithSize(data, count, 4)
	values := make([]float32, count)
	for i := 0; i < count; i++ {
		var readFromFile uint32
		strings.ReadNumber(binary.BigEndian, &readFromFile)
		values[i] = PurifyFloat32Value(rbxF32(readFromFile))
	}
	return values
}
func RefArray(data *Stream, count int) []int {
	if count < 1 {
		return []int{}
	}
	out := make([]int, count)
	refs := Int32Array(data, count)
	last := 0
	for i := 0; i < count; i++ {
		ref := last + refs[i]
		out[i] = ref
		last = ref
	}
	return out
}
