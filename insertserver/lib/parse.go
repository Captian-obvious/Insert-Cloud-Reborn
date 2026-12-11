/*
RBXM Parser Library
*/
package lib

import (
	"encoding/binary"
	"errors"
	"fmt"
	"os"
	"strconv"

	"github.com/klauspost/compress/zstd"
	"github.com/pierrec/lz4/v4"
)

const RBXFILE_HEADER string = "<roblox"
const BIN_FLAG string = "!"
const RBXM_SIG string = "\x89\xff\x0d\x0a\x1a\x0a"
const ZLIB_HEADER string = "\x28\xb5\x2f\xfd"
const xmlprefixthing string = "<?xml version='1.0' encoding='utf-8'?>"
const xmlprefixthing2 string = "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
const maxFileSizeMiB int = 20 //max file size (avoids memory overflow)
var zdec *zstd.Decoder

var validChunkIdents map[[4]byte]bool = map[[4]byte]bool{
	{'E', 'N', 'D', 0}:   true,
	{'I', 'N', 'S', 'T'}: true,
	{'M', 'E', 'T', 'A'}: true,
	{'P', 'R', 'N', 'T'}: true,
	{'P', 'R', 'O', 'P'}: true,
	{'S', 'I', 'G', 'N'}: true,
	{'S', 'S', 'T', 'R'}: true,
}

/*
CHUNK_MODULES={
    "INST":chunks.INST,
    "META":chunks.META,
    "PRNT":chunks.PRNT,
    "PROP":chunks.PROP,
    "SSTR":chunks.SSTR
    #SIGN and END\0 are not processed because they dont contain usable data
};
*/
/*
Processes RBXM Chunk Data

    Parameters:
        chunkStore - Dictionary to store Chunk values
        ident - Chunk Identifier
*/
type ChunkHandler func(data *Stream, rbxm *RBXM) error

var CHUNK_MODULES = map[[4]byte]ChunkHandler{
	{'I', 'N', 'S', 'T'}: INST,
	{'M', 'E', 'T', 'A'}: META,
	{'P', 'R', 'N', 'T'}: PRNT,
	{'P', 'R', 'O', 'P'}: PROP,
	{'S', 'S', 'T', 'R'}: SSTR,
}

func ProcessChunk(chunkStore map[[4]byte][]Chunk, ident [4]byte, rbxm *RBXM) error {
	chunks := chunkStore[ident]
	for _, chunk := range chunks {
		if handler, ok := CHUNK_MODULES[chunk.Header]; ok {
			err := handler(newStream(chunk.Data, false), rbxm)
			if err != nil {
				return err
			}
		}
	}
	return nil
}

/* Decompresses any RBXM Chunk */
func InitChunk(content *Stream, index int) (Chunk, error) {
	chunk := Chunk{
		InternalId:       index,
		Header:           [4]byte(content.Read(4, true)),
		DecompressedSize: 0,
		CompressedSize:   0,
	}
	content.ReadNumber(binary.LittleEndian, &(chunk.CompressedSize))
	content.ReadNumber(binary.LittleEndian, &(chunk.DecompressedSize))
	if [4]byte(content.Read(4, true)) != [4]byte{0, 0, 0, 0} {
		return chunk, errors.New("Invalid Chunk Header on chunk index " + strconv.FormatInt(int64(index), 10))
	}
	if chunk.CompressedSize == 0 {
		chunk.Data = content.Read(int(chunk.DecompressedSize), true)
		return chunk, nil
	}
	chunkData := content.Read(int(chunk.CompressedSize), true)
	chunk.Data = make([]byte, chunk.DecompressedSize)
	var err error
	if len(chunkData) >= 4 &&
		chunkData[0] == 0x28 && chunkData[1] == 0xB5 &&
		chunkData[2] == 0x2F && chunkData[3] == 0xFD {
		//zstd
		if zdec == nil {
			zdec, _ = zstd.NewReader(nil)
		}
		_, err = zdec.DecodeAll(chunkData, chunk.Data)
	} else {
		_, err = lz4.UncompressBlock(chunkData, chunk.Data)
	}
	if err != nil {
		return chunk, errors.New("Decompression failed on chunk index " + strconv.FormatInt(int64(index), 10) + " with error: " + err.Error())
	}
	return chunk, nil
}

/*
Reads an RBXM/RBXMX stream and returns its structured representation.

	Parameters:
	    data  - Raw RBXM/RBXMX XML content.

	Returns:
	    RBXM  - Parsed model tree.
	    error - Non-nil if the stream is malformed or unsupported.
*/
func Parse(data []byte) (*RBXM, error) {
	if len(data) > (maxFileSizeMiB * 1024 * 1024) {
		return nil, fmt.Errorf("File size is too large (exceeds %d MiB), please load a smaller file", maxFileSizeMiB)
	}
	if len(data) < len(xmlprefixthing) {
		return nil, fmt.Errorf("%s", "File has no or too little data.")
	}
	rawData := newStream(data, false)
	if rawData.ReadAsString(len(xmlprefixthing), false) == xmlprefixthing || rawData.ReadAsString(len(xmlprefixthing2), false) == xmlprefixthing2 {
		fmt.Println("Detected RBXMX file, switching to RBXMX parser...")
		return ParseXML(data)
	}
	if rawData.ReadAsString(len(RBXFILE_HEADER), true) != RBXFILE_HEADER {
		return nil, errors.New("Failed to parse file, it is not a valid RBXM/RBXMX file.")
	}
	if rawData.ReadAsString(1, true) != BIN_FLAG {
		fmt.Println("Detected RBXMX file, switching to RBXMX parser...")
		return ParseXML(data)
	}
	if rawData.ReadAsString(6, true) != RBXM_SIG {
		return nil, errors.New("Failed to parse file, it is not a valid RBXM file.")
	}
	if rawData.ReadAsString(2, true) != "\x00\x00" {
		return nil, errors.New("File version is not supported. Only version 0 is supported. IF YOU SEE THIS MESSAGE, CONTACT THE DEVELOPER, IT MEANS RBXM HAS CHANGED VERSIONS.")
	}
	var counts [2]uint32
	rawData.ReadNumber(binary.LittleEndian, &counts)
	rbxm := RBXM{
		Metadata:      map[string]any{},
		SharedStrings: []string{},
		ClassCount:    0,
		InstanceCount: 0,
		ClassRef:      make([]ClassRefEntry, counts[0]),
		InstRef:       make([]*Instance, counts[1]),
		Tree:          []*Instance{},
	}
	rbxm.ClassCount = counts[0]
	rbxm.InstanceCount = counts[1]
	chunkStore := make(map[[4]byte][]Chunk, len(validChunkIdents))
	if [8]byte(rawData.Read(8, true)) != [8]byte{0, 0, 0, 0, 0, 0, 0, 0} {
		return nil, errors.New("Failed to parse file, it is not a valid RBXM file.")
	}
	// its chunk time
	chunkIndex := 0
	hasReachedEndChunk := false
	for !hasReachedEndChunk {
		chunk, err := InitChunk(rawData, chunkIndex)
		if err != nil {
			return nil, err
		}
		ident := chunk.Header
		if ident == [4]byte{'E', 'N', 'D', 0} {
			hasReachedEndChunk = true
			break
		}
		if _, ok := validChunkIdents[ident]; !ok {
			return nil, errors.New("Unknown Chunk Identifier on chunk index: " + strconv.FormatInt(int64(chunkIndex), 10))
		}
		if _, ok := chunkStore[ident]; !ok {
			chunkStore[ident] = []Chunk{}
		}
		chunkStore[ident] = append(chunkStore[ident], chunk)
		chunkIndex++
	}
	err := ProcessChunk(chunkStore, [4]byte{'M', 'E', 'T', 'A'}, &rbxm)
	chunkStore[[4]byte{'M', 'E', 'T', 'A'}] = nil
	if err != nil {
		return nil, err
	}
	err = ProcessChunk(chunkStore, [4]byte{'S', 'S', 'T', 'R'}, &rbxm)
	chunkStore[[4]byte{'S', 'S', 'T', 'R'}] = nil
	if err != nil {
		return nil, err
	}
	err = ProcessChunk(chunkStore, [4]byte{'I', 'N', 'S', 'T'}, &rbxm)
	chunkStore[[4]byte{'I', 'N', 'S', 'T'}] = nil
	if err != nil {
		return nil, err
	}
	err = ProcessChunk(chunkStore, [4]byte{'P', 'R', 'O', 'P'}, &rbxm)
	chunkStore[[4]byte{'P', 'R', 'O', 'P'}] = nil
	if err != nil {
		return nil, err
	}
	err = ProcessChunk(chunkStore, [4]byte{'P', 'R', 'N', 'T'}, &rbxm)
	chunkStore[[4]byte{'P', 'R', 'N', 'T'}] = nil
	if err != nil {
		return nil, err
	}
	return &rbxm, err
}

/*
Reads an RBXM/RBXMX file and returns its structured representation.

	Parameters:
	    path  - Path to RBXM/RBXMX file

	Returns:
	    RBXM  - Parsed model tree.
	    error - Non-nil if the stream is malformed or unsupported.
*/
func ParseFile(path string) (*RBXM, error) {
	content, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("%s", "Failed to read file: "+err.Error())
	}
	return Parse(content)
}
